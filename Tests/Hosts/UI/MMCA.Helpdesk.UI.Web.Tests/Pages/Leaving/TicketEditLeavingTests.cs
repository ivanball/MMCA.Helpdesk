using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using AwesomeAssertions;
using Bunit;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Web;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Localization;
using MMCA.Common.Testing.UI;
using MMCA.Common.UI.Common.Interfaces;
using MMCA.Helpdesk.Tickets.Shared.Tickets;
using MMCA.Helpdesk.UI.Web.Components.Pages;
using MMCA.Helpdesk.UI.Web.Services;
using Moq;
using MudBlazor;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Pages.Leaving;

/// <summary>
/// A save of the create-and-edit page that ends after the person left it. Every case holds the write
/// open, goes to another page (which disposes this one) and only then lets the API answer: the message
/// says how the save ended, and the person stays where they went. A person who waited on the page is
/// taken to the ticket, which <see cref="TicketEditPageTests"/> covers.
/// </summary>
public sealed class TicketEditLeavingTests : BunitComponentTestBase
{
    private const int TicketId = 7;
    private const string Elsewhere = "/tickets";
    private const string Refusal = "The API said no.";

    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(10);

    private readonly Mock<IToastService> _toast = new();
    private readonly Mock<IAppDialogService> _dialog = new();
    private readonly HeldTicketApi _api = new();
    private readonly HttpClient _http;

    public TicketEditLeavingTests()
    {
        // Typed text is on the form, so the page asks before it is left; the person says leave.
        _dialog
            .Setup(d => d.ConfirmAsync(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<bool>()))
            .ReturnsAsync(true);
        Services.AddSingleton(_toast.Object);
        Services.AddSingleton(_dialog.Object);
        _http = new HttpClient(_api, disposeHandler: false) { BaseAddress = new Uri("http://api.test/") };
        Services.AddSingleton(new HelpdeskApiClient(_http));

        // After every Services.Add call: SetRendererInfo freezes the service provider.
        SetRendererInfo(new RendererInfo("Server", isInteractive: true));
    }

    private IStringLocalizer<TicketEdit> L => Services.GetRequiredService<IStringLocalizer<TicketEdit>>();

    private NavigationManager Nav => Services.GetRequiredService<NavigationManager>();

    private string CurrentPath => new Uri(Nav.Uri).AbsolutePath;

    [Theory]
    [InlineData(null)]
    [InlineData(TicketId)]
    public async Task GoodSave_AfterLeaving_SaysSo_AndThePersonStaysWhereTheyWent(int? id)
    {
        await SaveLeaveAndAnswer(id, HttpStatusCode.OK, JsonSerializer.Serialize(Ticket(), JsonSerializerOptions.Web));

        var saved = id is null ? L["Snackbar.Opened"].Value : L["Snackbar.Updated"].Value;
        _toast.Verify(t => t.Success(saved), Times.Once);
        NothingElseHappened();
    }

    [Theory]
    [InlineData(null)]
    [InlineData(TicketId)]
    public async Task RefusedSave_AfterLeaving_SaysSo_AndNothingElseHappens(int? id)
    {
        // The refusal names a field, which on an open page also puts the caret there.
        await SaveLeaveAndAnswer(id, HttpStatusCode.BadRequest, Problem(HttpStatusCode.BadRequest, "Validation", target: "Title"));

        TheFailureWasShownOnce();
        NothingElseHappened();
    }

    [Fact]
    public async Task StaleSave_AfterLeaving_SaysSo_AndNothingElseHappens()
    {
        // On an open page the conflict alert says it. Nobody sees that alert after leaving, so a message
        // has to: the API's own words, or the alert's.
        await SaveLeaveAndAnswer(TicketId, HttpStatusCode.PreconditionFailed, Problem(HttpStatusCode.PreconditionFailed, "Conflict", target: null));

        TheFailureWasShownOnce();
        NothingElseHappened();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _http.Dispose();
            _api.Dispose();
        }

        base.Dispose(disposing);
    }

    private static TicketDTO Ticket() => new()
    {
        Id = TicketId,
        RowVersion = [1],
        Title = "Printer jammed",
        // template:begin description
        Description = "Paper stuck in tray 2",
        // template:end description
        // template:begin status
        Status = TicketStatus.Open,
        // template:end status
        // template:begin owner
        RequesterUserId = 1,
        // template:end owner
    };

    private static string Problem(HttpStatusCode status, string type, string? target)
    {
        var error = new JsonObject { ["code"] = "Ticket.Refused", ["message"] = Refusal, ["type"] = type, ["target"] = target };
        return new JsonObject { ["status"] = (int)status, ["title"] = Refusal, ["errors"] = new JsonArray(error) }.ToJsonString();
    }

    private static void Type(IRenderedComponent<TicketEdit> cut, string label) =>
        cut.FindComponents<MudTextField<string>>().Single(box => box.Instance.Label == label).Find("input, textarea").Change("Typed");

    private async Task SaveLeaveAndAnswer(int? id, HttpStatusCode status, string body)
    {
        Nav.NavigateTo(id is null ? "/tickets/new" : string.Create(CultureInfo.InvariantCulture, $"/tickets/{id}/edit"));
        var cut = RenderUnderTest<TicketEdit>(parameters => parameters.Add(page => page.Id, id));
        await cut.WaitForAssertionAsync(() => cut.FindComponents<MudTextField<string>>().Should().NotBeEmpty());
        Type(cut, L["Field.Title"].Value);
        // template:begin description
        Type(cut, L["Field.Description"].Value);

        // template:end description
        var label = id is null ? L["Button.Create"].Value : L["Button.Save"].Value;
        var saving = cut.FindAll("button").Single(b => b.TextContent.Trim() == label).ClickAsync(new MouseEventArgs());
        await _api.WriteArrived.WaitAsync(Patience, Xunit.TestContext.Current.CancellationToken);

        await cut.InvokeAsync(() => Nav.NavigateTo(Elsewhere));
        CurrentPath.Should().Be(Elsewhere);
        await DisposeComponentsAsync();
        _api.ReadsBeforeTheAnswer = _api.Reads;

        _api.Answer(status, body);
        await saving.WaitAsync(Patience, Xunit.TestContext.Current.CancellationToken);
    }

    private void TheFailureWasShownOnce()
    {
        var conflict = L["Conflict.Message"].Value;
        _toast.Verify(
            t => t.Error(It.Is<string>(m => m.Contains(Refusal, StringComparison.Ordinal) || m.Contains(conflict, StringComparison.Ordinal))),
            Times.Once);
        _toast.Verify(t => t.Success(It.IsAny<string>()), Times.Never);
    }

    private void NothingElseHappened()
    {
        CurrentPath.Should().Be(Elsewhere, "the person left before the save ended");
        _api.Reads.Should().Be(_api.ReadsBeforeTheAnswer, "a page nobody looks at reloads nothing");
        JSInterop.Invocations.Select(call => call.Identifier).Should().NotContain(
            name => name.Contains("focus", StringComparison.OrdinalIgnoreCase),
            "a field of a page that is gone takes no focus");
        Renderer.UnhandledException.IsCompleted.Should().BeFalse("the renderer reports no error");
    }

    /// <summary>
    /// Stands in for the API host: a read answers the one ticket at once, and a write waits until the
    /// test answers it, or ends as cancelled when the page cancels it.
    /// </summary>
    private sealed class HeldTicketApi : HttpMessageHandler
    {
        private readonly TaskCompletionSource _writeArrived = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly TaskCompletionSource<HttpResponseMessage> _answer = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private int _reads;

        public Task WriteArrived => _writeArrived.Task;

        public int Reads => Volatile.Read(ref _reads);

        public int ReadsBeforeTheAnswer { get; set; }

        public void Answer(HttpStatusCode status, string body) => _answer.SetResult(Json(status, body));

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            if (request.Method == HttpMethod.Get)
            {
                Interlocked.Increment(ref _reads);
                return Task.FromResult(Json(HttpStatusCode.OK, JsonSerializer.Serialize(Ticket(), JsonSerializerOptions.Web)));
            }

            _writeArrived.TrySetResult();
            return _answer.Task.WaitAsync(cancellationToken);
        }

        private static HttpResponseMessage Json(HttpStatusCode status, string body) =>
            new(status) { Content = new StringContent(body, Encoding.UTF8, "application/json") };
    }
}
