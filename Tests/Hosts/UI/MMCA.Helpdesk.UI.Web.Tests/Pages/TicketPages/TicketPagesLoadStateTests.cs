using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Json;
using AwesomeAssertions;
using Bunit;
using Microsoft.AspNetCore.Components;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Localization;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Testing.UI.Pages;
using MMCA.Common.UI.Common.Interfaces;
using MMCA.Helpdesk.Tickets.Shared.Tickets;
using MMCA.Helpdesk.UI.Web.Components.Pages.TicketPages;
using MMCA.Helpdesk.UI.Web.Services;
using Moq;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Pages.TicketPages;

/// <summary>
/// What each page that opens one ticket shows while the ticket is not on the page: the wait, "not
/// found" for a missing ticket, or an error with Retry when the call failed. The framework's shared
/// facts run once per page, and two facts of this app join them: the page body alone reports a failed
/// first load, and a failed load of another ticket never leaves the previous one on the page.
/// </summary>
public static class TicketPagesLoadStateTests
{
    public sealed class DetailPage : LoadStateTests<TicketDetail>;

    // template:begin status
    public sealed class StatusPage : LoadStateTests<TicketStatusChange>
    {
        // This page names no ticket text, so the ticket's current status is what tells two tickets apart.
        protected override string RecordMarker(int id) => $"<b>{Text($"Status.{CreateRecord(id).Status}")}</b>";
    }

    // template:end status
    public sealed class EditPage : LoadStateTests<TicketEdit>;

    public abstract class LoadStateTests<TPage> : DetailPageLoadStateTestsBase<TPage, int, TicketDTO>
        where TPage : class, IComponent
    {
        private readonly Mock<IToastService> _toast = new();
        private readonly FakeTicketApi _api = new();
        private readonly HttpClient _http;

        protected LoadStateTests()
        {
            Services.AddSingleton(_toast.Object);
            Services.AddSingleton(Mock.Of<IAppDialogService>());
            _http = new HttpClient(_api, disposeHandler: false) { BaseAddress = new Uri("http://api.test/") };
            Services.AddSingleton(new HelpdeskApiClient(_http));

            // After every Services.Add call: SetRendererInfo freezes the service provider.
            SetRendererInfo(new RendererInfo("Server", isInteractive: true));
        }

        protected override int LoadedId => 7;

        protected override int OtherId => 9;

        protected override string NotFoundText => Text("Load.NotFound", LoadedId);

        protected override string LoadFailedText => Text("Load.Failed", LoadedId);

        protected override string LoadingLabel => Text("Loading", LoadedId);

        [Theory]
        [InlineData(HttpStatusCode.NotFound)]
        [InlineData(HttpStatusCode.InternalServerError)]
        public void AFailedFirstLoad_IsStatedByThePageBody_WithoutAToast(HttpStatusCode answer)
        {
            SetupFetch(LoadedId, () => Task.FromResult(Refusal(answer)));

            var cut = RenderPage(LoadedId);

            var stated = answer == HttpStatusCode.NotFound ? NotFoundText : LoadFailedText;
            cut.WaitForAssertion(() => cut.Markup.Should().Contain(stated));
            _toast.Invocations.Should().BeEmpty();
        }

        [Theory]
        [InlineData(HttpStatusCode.NotFound)]
        [InlineData(HttpStatusCode.InternalServerError)]
        public void WhenTheNextTicketCannotBeRead_ThePageSaysSo_AndDropsThePreviousTicket(HttpStatusCode answer)
        {
            SetupFetch(LoadedId, () => Task.FromResult(Result.Success(CreateRecord(LoadedId))));
            SetupFetch(OtherId, () => Task.FromResult(Refusal(answer)));
            var cut = RenderPage(LoadedId);
            cut.WaitForAssertion(() => cut.Markup.Should().Contain(RecordMarker(LoadedId)));

            cut.Render(parameters => parameters.TryAdd(IdParameterName, OtherId));

            var stated = Text(answer == HttpStatusCode.NotFound ? "Load.NotFound" : "Load.Failed", OtherId);
            cut.WaitForAssertion(() => cut.Markup.Should().Contain(stated));
            cut.Markup.Should().NotContain(RecordMarker(LoadedId));
            _toast.Invocations.Should().BeEmpty();
        }

        protected override TicketDTO CreateRecord(int id) => new()
        {
            Id = id,
            RowVersion = [1],
            Title = string.Create(CultureInfo.InvariantCulture, $"Printer {id} jammed"),
            // template:begin description
            Description = "Paper stuck in tray 2",
            // template:end description
            // template:begin status
            Status = id == LoadedId ? TicketStatus.InProgress : TicketStatus.Resolved,
            // template:end status
            // template:begin owner
            RequesterUserId = 1,
            // template:end owner
        };

        protected override string RecordMarker(int id) => CreateRecord(id).Title;

        protected override void SetupFetch(int id, Func<Task<Result<TicketDTO>>> fetch) => _api.Answers[id] = fetch;

        // A key without a text reads as the key itself, on the page and here alike, so its absence has
        // to fail the test rather than match.
        protected string Text(string key, params object[] arguments)
        {
            var text = Services.GetRequiredService<IStringLocalizer<TPage>>()[key, arguments];
            text.ResourceNotFound.Should().BeFalse("the page has a text for {0}", key);
            return text.Value;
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

        private Result<TicketDTO> Refusal(HttpStatusCode answer) => Result.Failure<TicketDTO>(
            answer == HttpStatusCode.NotFound ? NotFoundError : Error.Unexpected("Http.Unavailable", "The service is unavailable."));
    }

    /// <summary>
    /// Stands in for the API host: a read of a ticket answers what the test set for its id, a not-found
    /// failure as 404 and any other as 500.
    /// </summary>
    private sealed class FakeTicketApi : HttpMessageHandler
    {
        public Dictionary<int, Func<Task<Result<TicketDTO>>>> Answers { get; } = [];

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            // The path is /Tickets/{id}/details.
            var id = int.Parse(request.RequestUri!.Segments[2].TrimEnd('/'), CultureInfo.InvariantCulture);
            var result = await Answers[id]();
            if (result.TryGetValue(out var ticket))
            {
                return Json(HttpStatusCode.OK, JsonSerializer.Serialize(ticket, JsonSerializerOptions.Web));
            }

            var missing = result.Errors.Any(error => error.Type == ErrorType.NotFound);
            return Json(missing ? HttpStatusCode.NotFound : HttpStatusCode.InternalServerError, "{}");
        }

        private static HttpResponseMessage Json(HttpStatusCode status, string body) =>
            new(status) { Content = new StringContent(body, Encoding.UTF8, "application/json") };
    }
}
