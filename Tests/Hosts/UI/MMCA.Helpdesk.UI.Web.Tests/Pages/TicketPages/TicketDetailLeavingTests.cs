using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using AwesomeAssertions;
using Bunit;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Routing;
using Microsoft.AspNetCore.Components.Web;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Localization;
using MMCA.Common.Testing.UI;
using MMCA.Common.UI.Common.Interfaces;
using MMCA.Helpdesk.Tickets.Shared.Tickets;
using MMCA.Helpdesk.UI.Web.Components.Pages.TicketPages;
using MMCA.Helpdesk.UI.Web.Services;
using Moq;
using MudBlazor;
using MudBlazor.Extensions;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Pages.TicketPages;

/// <summary>
/// An action of the detail page that ends after the person left the ticket. The write is held open, the
/// person goes elsewhere and only then the API answers. Going to another page disposes this one; going
/// to another ticket keeps it and changes its id, because the router reuses the page for the same route.
/// Either way the message says how the action ended and what the person now looks at is left alone.
/// </summary>
public sealed class TicketDetailLeavingTests : BunitComponentTestBase
{
    private const int TicketId = 7;
    private const int NextId = 8;
    private const string Elsewhere = "/tickets/new";
    private const string Refusal = "The API said no.";

    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(10);

    private readonly Mock<IToastService> _toast = new();
    private readonly Mock<IAppDialogService> _dialog = new();
    private readonly HeldTicketApi _api = new();
    private readonly HttpClient _http;

    public TicketDetailLeavingTests()
    {
        // The delete asks first, and the person says yes.
        _dialog.SetReturnsDefault(Task.FromResult(true));
        Services.AddSingleton(_toast.Object);
        Services.AddSingleton(_dialog.Object);
        _http = new HttpClient(_api, disposeHandler: false) { BaseAddress = new Uri("http://api.test/") };
        Services.AddSingleton(new HelpdeskApiClient(_http));

        // After every Services.Add call: SetRendererInfo freezes the service provider.
        SetRendererInfo(new RendererInfo("Server", isInteractive: true));
    }

    private IStringLocalizer<TicketDetail> L => Services.GetRequiredService<IStringLocalizer<TicketDetail>>();

    private NavigationManager Nav => Services.GetRequiredService<NavigationManager>();

    private string CurrentPath => new Uri(Nav.Uri).AbsolutePath;

    [Fact]
    public async Task GoodDelete_AfterLeaving_SaysSo_AndThePersonStaysWhereTheyWent()
    {
        await PressLeaveAndAnswer("Button.Delete", HttpStatusCode.NoContent);

        _toast.Verify(t => t.Success(L["Snackbar.Deleted"].Value), Times.Once);
        await NothingElseHappened();
    }

    [Fact]
    public async Task RefusedDelete_AfterLeaving_SaysSo_AndNothingElseHappens()
    {
        await PressLeaveAndAnswer("Button.Delete", HttpStatusCode.UnprocessableEntity);

        _toast.Verify(t => t.Error(It.Is<string>(m => m.Contains(Refusal, StringComparison.Ordinal))), Times.Once);
        _toast.Verify(t => t.Success(It.IsAny<string>()), Times.Never);
        await NothingElseHappened();
    }

    [Fact]
    public async Task GoodDetailsSave_AfterLeaving_SaysSo_AndReloadsNothing()
    {
        // On an open page this save reads the ticket again.
        await PressLeaveAndAnswer("Button.SaveDetails", HttpStatusCode.NoContent);

        _toast.Verify(t => t.Success(L["Snackbar.Updated"].Value), Times.Once);
        await NothingElseHappened();
    }

    [Theory]
    [InlineData("Button.Delete")]
    [InlineData("Button.SaveDetails")]
    // template:begin child
    [InlineData("Button.AddComment")]
    // template:end child
    public async Task GoodAction_EndingOnTheNextTicket_LeavesThatTicketAlone(string action)
    {
        var (router, saving) = await PressOnTheFirstTicket(action);
        var page = router.FindComponent<TicketDetail>().Instance;
        await router.InvokeAsync(() => Nav.NavigateTo(Path(NextId)));
        await router.WaitForAssertionAsync(() => Box(router, "Field.Title").Instance.GetState(x => x.Value).Should().Be(Title(NextId)));
        router.FindComponent<TicketDetail>().Instance.Should().BeSameAs(page, "the router keeps the page and changes its id");
        Type(router, "Field.Title", "Typed on the next one");
        // template:begin child
        Type(router, "Field.Comment", "Typed on the next one");
        // template:end child
        var reads = _api.Reads;

        _api.Answer(HttpStatusCode.NoContent);
        await saving.WaitAsync(Patience, Xunit.TestContext.Current.CancellationToken);

        CurrentPath.Should().Be(Path(NextId), "the person is on the next ticket");
        _api.Reads.Should().Be(reads, "a write of the ticket the person left reloads nothing");
        Box(router, "Field.Title").Instance.GetState(x => x.Value).Should().Be("Typed on the next one");
        // template:begin child
        Box(router, "Field.Comment").Instance.GetState(x => x.Value).Should().Be("Typed on the next one");
        // template:end child
        await Press(router, "Button.SaveDetails").WaitAsync(Patience, Xunit.TestContext.Current.CancellationToken);
        _api.Writes[^1].Should().Be(string.Create(CultureInfo.InvariantCulture, $"PUT /Tickets/{NextId}"), "the next ticket's buttons work");
        Renderer.UnhandledException.IsCompleted.Should().BeFalse("the renderer reports no error");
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

    private static string Path(int id) => string.Create(CultureInfo.InvariantCulture, $"/tickets/{id}");

    private static string Title(int id) => string.Create(CultureInfo.InvariantCulture, $"Printer {id} jammed");

    private IRenderedComponent<MudTextField<string>> Box(IRenderedComponent<Router> router, string label) =>
        router.FindComponents<MudTextField<string>>().Single(box => box.Instance.Label == L[label].Value);

    private void Type(IRenderedComponent<Router> router, string label, string text) =>
        Box(router, label).Find("input, textarea").Change(text);

    private Task Press(IRenderedComponent<Router> router, string label) =>
        router.FindAll("button").Single(b => b.TextContent.Trim() == L[label].Value).ClickAsync(new MouseEventArgs());

    /// <summary>Opens the first ticket through the router and presses a button whose write stays open.</summary>
    private async Task<(IRenderedComponent<Router> Router, Task Saving)> PressOnTheFirstTicket(string action)
    {
        Nav.NavigateTo(Path(TicketId));
        var router = Render<Router>(parameters => parameters
            .Add(r => r.AppAssembly, typeof(TicketDetail).Assembly)
            .Add(r => r.Found, route => builder =>
            {
                builder.OpenComponent<RouteView>(0);
                builder.AddComponentParameter(1, nameof(RouteView.RouteData), route);
                builder.CloseComponent();
            }));
        await router.WaitForAssertionAsync(() => Box(router, "Field.Title").Instance.GetState(x => x.Value).Should().Be(Title(TicketId)));
        // template:begin child
        Type(router, "Field.Comment", "Tried tray 2");
        // template:end child
        var saving = Press(router, action);
        await _api.WriteArrived.WaitAsync(Patience, Xunit.TestContext.Current.CancellationToken);
        return (router, saving);
    }

    private async Task PressLeaveAndAnswer(string action, HttpStatusCode status)
    {
        var (router, saving) = await PressOnTheFirstTicket(action);
        await router.InvokeAsync(() => Nav.NavigateTo(Elsewhere));
        CurrentPath.Should().Be(Elsewhere);
        router.FindComponents<TicketDetail>().Should().BeEmpty("the router disposed the page");
        _api.ReadsBeforeTheAnswer = _api.Reads;

        _api.Answer(status);
        await saving.WaitAsync(Patience, Xunit.TestContext.Current.CancellationToken);
    }

    private async Task NothingElseHappened()
    {
        CurrentPath.Should().Be(Elsewhere, "the person left before the action ended");
        _api.Reads.Should().Be(_api.ReadsBeforeTheAnswer, "a page nobody looks at reloads nothing");
        JSInterop.Invocations.Select(call => call.Identifier).Should().NotContain(
            name => name.Contains("focus", StringComparison.OrdinalIgnoreCase),
            "a field of a page that is gone takes no focus");
        (Renderer.UnhandledException.IsCompletedSuccessfully ? await Renderer.UnhandledException : null).Should().BeNull("the renderer reports no error");
    }

    /// <summary>
    /// Stands in for the API host: a read answers the ticket it asks for at once, the first write waits
    /// until the test answers it, or ends as cancelled when the page cancels it, and later ones succeed.
    /// </summary>
    private sealed class HeldTicketApi : HttpMessageHandler
    {
        private readonly Lock _gate = new();
        private readonly List<string> _writes = [];
        private readonly TaskCompletionSource _writeArrived = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly TaskCompletionSource<HttpResponseMessage> _answer = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private int _reads;

        public Task WriteArrived => _writeArrived.Task;

        public int Reads => Volatile.Read(ref _reads);

        public int ReadsBeforeTheAnswer { get; set; }

        /// <summary>Gets the method and path of every write, in order.</summary>
        public IReadOnlyList<string> Writes
        {
            get
            {
                lock (_gate)
                {
                    return [.. _writes];
                }
            }
        }

        public void Answer(HttpStatusCode status)
        {
            var error = new JsonObject { ["code"] = "Ticket.Refused", ["message"] = Refusal, ["type"] = "Invariant" };
            var problem = new JsonObject { ["status"] = (int)status, ["title"] = Refusal, ["errors"] = new JsonArray(error) };
            _answer.SetResult(status == HttpStatusCode.NoContent ? new HttpResponseMessage(status) : Json(status, problem.ToJsonString()));
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            var path = request.RequestUri!.AbsolutePath;
            if (request.Method == HttpMethod.Get)
            {
                Interlocked.Increment(ref _reads);
                var id = path.Contains(string.Create(CultureInfo.InvariantCulture, $"/{NextId}"), StringComparison.Ordinal) ? NextId : TicketId;
                return Task.FromResult(Json(HttpStatusCode.OK, JsonSerializer.Serialize(Ticket(id), JsonSerializerOptions.Web)));
            }

            bool first;
            lock (_gate)
            {
                _writes.Add($"{request.Method} {path}");
                first = _writes.Count == 1;
            }

            _writeArrived.TrySetResult();
            return first ? _answer.Task.WaitAsync(cancellationToken) : Task.FromResult(new HttpResponseMessage(HttpStatusCode.NoContent));
        }

        private static TicketDTO Ticket(int id) => new()
        {
            Id = id,
            RowVersion = [1],
            Title = Title(id),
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

        private static HttpResponseMessage Json(HttpStatusCode status, string body) =>
            new(status) { Content = new StringContent(body, Encoding.UTF8, "application/json") };
    }
}
