using System.Globalization;
using Microsoft.AspNetCore.Components;
// template:begin signInOwner
using Microsoft.AspNetCore.Components.Authorization;
// template:end signInOwner
using Microsoft.Extensions.Localization;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.UI.Common;
using MMCA.Common.UI.Common.Interfaces;
using MMCA.Helpdesk.Tickets.Shared.Tickets;
using MMCA.Helpdesk.UI.Web.Services;
using MudBlazor;

namespace MMCA.Helpdesk.UI.Web.Components.Pages.TicketPages;

/// <summary>
/// The create-and-edit page of a ticket: <c>/tickets/new</c> creates one, <c>/tickets/{Id}/edit</c>
/// changes the details of an existing one. A save first checks the required fields on the page, then
/// sends the write; the API's answer decides what happens next.
/// <list type="bullet">
///   <item>Success navigates to the ticket's detail page.</item>
///   <item>A refused field (the API's validation or invariant message, translated by the module's
///   error resources) lands on the field it names, and the whole failure is toasted.</item>
///   <item>A stale edit (the API answers 412 because the row version this page read is no longer the
///   current one) shows an alert that offers to reload the ticket. The page never retries the write
///   with the newer version on its own, so nothing is overwritten silently.</item>
/// </list>
/// Leaving with typed text that was not saved asks first (<c>UnsavedChangesGuard</c>). A save the person
/// did not wait for is not cancelled: its toast still says how it ended, and nothing else happens.
/// </summary>
public partial class TicketEdit
{
    private TicketDTO? _ticket;
    private string _title = string.Empty;
    // template:begin description
    private string _description = string.Empty;
    // template:end description
    private bool _busy;
    private bool _conflict;

    // Validation state per field: the message the field shows, or null when it is valid. A rejected
    // save marks the control and puts focus on it rather than only raising a toast (WCAG 3.3.1 / 3.3.3).
    private MudTextField<string>? _titleField;
    private string? _titleError;

    // template:begin description
    private MudTextField<string>? _descriptionField;
    private string? _descriptionError;

    // template:end description
    /// <summary>Gets or sets the ticket to edit, or <see langword="null"/> to create a new one.</summary>
    [Parameter] public int? Id { get; set; }

    // template:begin signInOwner
    /// <summary>Gets or sets the signed-in person, cascaded by the router (the requester of a new ticket).</summary>
    [CascadingParameter] private Task<AuthenticationState>? AuthenticationState { get; set; }

    // template:end signInOwner
    [Inject] private HelpdeskApiClient Api { get; set; } = default!;

    [Inject] private IToastService Toast { get; set; } = default!;

    [Inject] private NavigationManager Nav { get; set; } = default!;

    [Inject] private IStringLocalizer<TicketEdit> L { get; set; } = default!;

    private bool IsNew => Id is null;

    private string BrowserTab => Id is { } id ? L["Browser.Tab.Edit", id].Value : L["Browser.Tab.New"].Value;

    private string Heading => Id is { } id ? L["Heading.Edit", id].Value : L["Heading.New"].Value;

    // Back and Cancel lead where the user most likely came from: the list for a new ticket, the
    // ticket's own detail page for an edit.
    private string BackUrl => Id is { } id ? DetailUrl(id) : "/tickets";

    /// <inheritdoc />
    protected override async Task OnParametersSetAsync()
    {
        // The same instance serves both routes, so moving between them starts from a clean page.
        _conflict = false;
        ClearFieldErrors();

        if (Id is { } id)
        {
            if (_ticket?.Id != id)
            {
                _ticket = null;
            }

            await LoadAsync(id);
            return;
        }

        _ticket = null;
        _title = string.Empty;
        // template:begin description
        _description = string.Empty;
        // template:end description
        _busy = false;
        ClearDirty();
    }

    private static string DetailUrl(int id) => string.Create(CultureInfo.InvariantCulture, $"/tickets/{id}");

    private async Task<bool> LoadAsync(int id)
    {
        var (token, generation) = BeginLoad();
        _busy = true;
        try
        {
            // CompleteLoad records the outcome for the page body and answers false for a failure and
            // for a load a newer one superseded.
            var result = await Api.GetTicketAsync(id, token);
            if (CompleteLoad(generation, result) && result.TryGetValue(out var ticket))
            {
                _ticket = ticket;
                _title = ticket.Title;
                // template:begin description
                _description = ticket.Description;
                // template:end description
                ClearDirty();
                return true;
            }

            // The page body states a failed first load; a failed reload leaves the form as it is, so
            // only the toast says it.
            if (_ticket is not null && LoadGuard.IsCurrent(generation))
            {
                Toast.Error(L["Snackbar.LoadFailed", result.LocalizedErrorMessage(L) ?? string.Empty]);
            }

            return false;
        }
        finally
        {
            _busy = false;
        }
    }

    // The conflict alert's action, and Retry after a failed first load: read the current version again,
    // replacing what the form holds with what is stored now. The alert stays when the read fails, so
    // the user can try again.
    private async Task ReloadAsync()
    {
        if (Id is not { } id)
        {
            return;
        }

        ClearFieldErrors();
        if (await LoadAsync(id))
        {
            _conflict = false;
        }
    }

    private async Task SaveAsync()
    {
        _conflict = false;

        // One accumulator per field rather than one boolean expression: each optional field of the
        // scaffold then occupies its own lines, which is what lets a shape drop it whole.
        _titleError = string.IsNullOrWhiteSpace(_title) ? L["Validation.TitleRequired"].Value : null;
        // template:begin description
        _descriptionError = string.IsNullOrWhiteSpace(_description) ? L["Validation.DescriptionRequired"].Value : null;
        // template:end description
        if (HasFieldErrors())
        {
            // The toast alone is a WCAG 3.3.1 gap: it says something is wrong, never which control.
            // The per-field messages above put the text on the control; this puts the caret there too.
            Toast.Warning(L["Snackbar.RequiredFields"]);
            await FocusFirstInvalidAsync();
            return;
        }

        // The page token as the save starts. It is cancelled when the person leaves: for another page, or
        // for another ticket's form, which this same instance then shows.
        var pageToken = PageToken;
        _busy = true;
        try
        {
            if (Id is { } id)
            {
                await UpdateAsync(id);
            }
            else
            {
                await CreateAsync();
            }
        }
        finally
        {
            if (!pageToken.IsCancellationRequested)
            {
                _busy = false;
            }
        }
    }

    private async Task CreateAsync()
    {
        var pageToken = PageToken;
        // template:begin signInSwap
        // template:begin owner
        // The requester is the person who is signed in, as on the list page's quick form.
        // template:end owner
        var result = await Api.CreateTicketAsync(_title, _description, requesterUserId: await SignedInAccount.IdAsync(AuthenticationState));
        // template:end signInSwap
        if (result.TryGetValue(out var created))
        {
            Toast.Success(L["Snackbar.Opened"]);
            if (!pageToken.IsCancellationRequested)
            {
                ClearDirty();
                Nav.NavigateTo(DetailUrl(created.Id));
            }

            return;
        }

        Toast.Error(L["Snackbar.OpenFailed", result.LocalizedErrorMessage(L) ?? string.Empty]);
        if (!pageToken.IsCancellationRequested)
        {
            await ShowFieldErrorsAsync(result);
        }
    }

    private async Task UpdateAsync(int id)
    {
        // The write is conditional on the version this page read (ADR-035), so it needs the ticket in
        // hand. The form only renders once it is there; the local makes that fact explicit.
        var ticket = _ticket;
        if (ticket is null)
        {
            return;
        }

        var pageToken = PageToken;
        var result = await Api.UpdateTicketAsync(id, _title, _description, ticket.RowVersion);
        if (result.IsSuccess)
        {
            Toast.Success(L["Snackbar.Updated"]);
            if (!pageToken.IsCancellationRequested)
            {
                ClearDirty();
                Nav.NavigateTo(DetailUrl(id));
            }

            return;
        }

        // The API answers a stale version with 412 and a Conflict error; the alert takes it from here,
        // unless the person left and would never see it.
        if (result.HasErrorType(ErrorType.Conflict) && !pageToken.IsCancellationRequested)
        {
            _conflict = true;
            return;
        }

        Toast.Error(L["Snackbar.UpdateFailed", result.LocalizedErrorMessage(L) ?? string.Empty]);
        if (!pageToken.IsCancellationRequested)
        {
            await ShowFieldErrorsAsync(result);
        }
    }

    private Task ShowFieldErrorsAsync(Result result)
    {
        // The messages the API sent for one field, verbatim: they arrive translated already.
        _titleError = result.FieldErrorMessage(nameof(TicketDTO.Title));
        // template:begin description
        _descriptionError = result.FieldErrorMessage(nameof(TicketDTO.Description));
        // template:end description
        return FocusFirstInvalidAsync();
    }

    private bool HasFieldErrors()
    {
        bool invalid = _titleError is not null;
        // template:begin description
        invalid = invalid || _descriptionError is not null;
        // template:end description
        return invalid;
    }

    // template:begin descriptionPair
    private void ClearFieldErrors()
    {
        _titleError = null;
        _descriptionError = null;
    }
    // template:end descriptionPair

    // First invalid control wins, in visual order, which is what a sighted user would reach first too.
    // Each optional field adds one line that only fills the slot while no earlier field has.
    private async Task FocusFirstInvalidAsync()
    {
        var first = _titleError is not null ? _titleField : null;
        // template:begin description
        first ??= _descriptionError is not null ? _descriptionField : null;
        // template:end description
        if (first is not null)
        {
            await first.FocusAsync();
        }
    }
}
