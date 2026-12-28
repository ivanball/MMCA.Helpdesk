using System.Globalization;
using Microsoft.AspNetCore.Components;
using Microsoft.Extensions.Localization;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.UI.Common;
using MMCA.Common.UI.Common.Interfaces;
using MMCA.Common.UI.Services.Navigation;
using MMCA.Helpdesk.Tickets.Shared.Tickets;
using MMCA.Helpdesk.UI.Web.Services;

namespace MMCA.Helpdesk.UI.Web.Components.Pages.TicketPages;

/// <summary>
/// A task page: it performs ONE command on ONE ticket, changing its status, and then returns the user
/// to the page named by the <c>returnUrl</c> query value (the list sends <c>/tickets</c>), or to the
/// ticket's detail page when there is none.
/// <list type="bullet">
///   <item>Success toasts and navigates back.</item>
///   <item>A refusal (for example a status the aggregate does not allow) is toasted with the API's
///   message and the page stays, so the user can choose again or leave.</item>
///   <item>A stale change (the API answers 412 because the row version this page read is no longer
///   the current one) shows an alert that offers to reload the ticket. The page never retries the
///   write with the newer version on its own, so nothing is overwritten silently.</item>
/// </list>
/// A change the person did not wait for is not cancelled: its toast still says how it ended, and nothing
/// else happens.
/// </summary>
public partial class TicketStatusChange
{
    private TicketDTO? _ticket;
    private TicketStatus _status;
    private bool _busy;
    private bool _conflict;

    /// <summary>Gets or sets the ticket whose status is changed.</summary>
    [Parameter] public int Id { get; set; }

    /// <summary>
    /// Gets or sets where to go back to: an app-relative path such as <c>/tickets</c>. Anything else
    /// (an absolute address, a protocol-relative one, a path with a backslash or a control character)
    /// is ignored, so the page cannot be made to send the user off the site.
    /// </summary>
    [SupplyParameterFromQuery(Name = "returnUrl")]
    public string? ReturnPath { get; set; }

    [Inject] private HelpdeskApiClient Api { get; set; } = default!;

    [Inject] private IToastService Toast { get; set; } = default!;

    [Inject] private NavigationManager Nav { get; set; } = default!;

    [Inject] private IStringLocalizer<TicketStatusChange> L { get; set; } = default!;

    private string ReturnTarget =>
        ReturnUrlProtector.Sanitize(ReturnPath, string.Create(CultureInfo.InvariantCulture, $"/tickets/{Id}"));

    /// <inheritdoc />
    protected override async Task OnParametersSetAsync()
    {
        _conflict = false;
        if (_ticket?.Id != Id)
        {
            _ticket = null;
        }

        await LoadAsync();
    }

    private async Task<bool> LoadAsync()
    {
        var (token, generation) = BeginLoad();
        _busy = true;
        try
        {
            // CompleteLoad records the outcome for the page body and answers false for a failure and
            // for a load a newer one superseded.
            var result = await Api.GetTicketAsync(Id, token);
            if (CompleteLoad(generation, result) && result.TryGetValue(out var ticket))
            {
                _ticket = ticket;
                _status = ticket.Status;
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
    // which also resets the choice to the status stored now. The alert stays when the read fails, so
    // the user can try again.
    private async Task ReloadAsync()
    {
        if (await LoadAsync())
        {
            _conflict = false;
        }
    }

    private async Task SaveAsync()
    {
        // The write is conditional on the version this page read (ADR-035), so it needs the ticket in
        // hand. The form only renders once it is there; the local makes that fact explicit.
        var ticket = _ticket;
        if (ticket is null)
        {
            return;
        }

        // The page token as the save starts. It is cancelled when the person leaves: for another page, or
        // for the same page of another ticket, which this same instance then shows.
        var pageToken = PageToken;
        _conflict = false;
        _busy = true;
        try
        {
            var result = await Api.ChangeTicketStatusAsync(Id, _status, ticket.RowVersion);
            if (result.IsSuccess)
            {
                Toast.Success(L["Snackbar.StatusUpdated"]);
                if (!pageToken.IsCancellationRequested)
                {
                    Nav.NavigateTo(ReturnTarget);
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

            Toast.Error(L["Snackbar.StatusChangeFailed", result.LocalizedErrorMessage(L) ?? string.Empty]);
        }
        finally
        {
            if (!pageToken.IsCancellationRequested)
            {
                _busy = false;
            }
        }
    }
}
