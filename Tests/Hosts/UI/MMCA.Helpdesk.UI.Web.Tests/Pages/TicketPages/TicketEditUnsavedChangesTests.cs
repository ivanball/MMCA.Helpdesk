using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Json;
using AwesomeAssertions;
using Bunit;
using Microsoft.AspNetCore.Components;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Localization;
using MMCA.Common.Testing.UI;
using MMCA.Common.UI.Common.Interfaces;
using MMCA.Helpdesk.Tickets.Shared.Tickets;
using MMCA.Helpdesk.UI.Web.Components.Pages.TicketPages;
using MMCA.Helpdesk.UI.Web.Services;
using Moq;
using MudBlazor;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Pages.TicketPages;

/// <summary>
/// Leaving the create-and-edit page. Typed text that was not saved asks once, and the answer decides
/// where the user is; a page with nothing to lose, a good save included, asks nothing. Every case runs
/// on the create form (no id) and on the edit form.
/// </summary>
public sealed class TicketEditUnsavedChangesTests : BunitComponentTestBase
{
    private const int TicketId = 7;
    private const string Elsewhere = "/tickets";

    private readonly Mock<IAppDialogService> _dialog = new();
    private readonly FakeTicketApi _api = new();
    private readonly HttpClient _http;

    public TicketEditUnsavedChangesTests()
    {
        Services.AddSingleton(Mock.Of<IToastService>());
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
    public async Task TypedText_Leaving_AsksOnce_AndStayKeepsThePageAndTheText(int? id)
    {
        Answer(leave: false);
        var cut = RenderForm(id);
        Type(cut, L["Field.Title"].Value, "Typed");

        await Leave(cut);

        _dialog.Invocations.Should().ContainSingle();
        CurrentPath.Should().Be(FormPath(id));
        Box(cut, L["Field.Title"].Value).Find("input, textarea").GetAttribute("value").Should().Be("Typed");
    }

    [Theory]
    [InlineData(null)]
    [InlineData(TicketId)]
    public async Task TypedText_Leaving_AsksOnce_AndLeaveLeaves(int? id)
    {
        Answer(leave: true);
        var cut = RenderForm(id);
        Type(cut, L["Field.Title"].Value, "Typed");

        await Leave(cut);

        _dialog.Invocations.Should().ContainSingle();
        CurrentPath.Should().Be(Elsewhere);
    }

    // template:begin description
    [Theory]
    [InlineData(null)]
    [InlineData(TicketId)]
    public async Task TypedDescriptionAlone_Leaving_AsksToo(int? id)
    {
        Answer(leave: false);
        var cut = RenderForm(id);
        Type(cut, L["Field.Description"].Value, "Typed");

        await Leave(cut);

        _dialog.Invocations.Should().ContainSingle();
        CurrentPath.Should().Be(FormPath(id));
    }

    // template:end description
    [Theory]
    [InlineData(null)]
    [InlineData(TicketId)]
    public async Task NothingTyped_Leaving_AsksNothing(int? id)
    {
        Answer(leave: false);
        var cut = RenderForm(id);

        await Leave(cut);

        CurrentPath.Should().Be(Elsewhere);
        _dialog.Invocations.Should().BeEmpty();
    }

    [Theory]
    [InlineData(null)]
    [InlineData(TicketId)]
    public async Task FailedSave_Leaving_StillAsks(int? id)
    {
        Answer(leave: false);
        _api.WriteAnswer = HttpStatusCode.InternalServerError;
        var cut = RenderForm(id);
        Fill(cut);
        Save(cut, id);
        await cut.WaitForAssertionAsync(() => _api.Writes.Should().Be(1));
        CurrentPath.Should().Be(FormPath(id));

        await Leave(cut);

        _dialog.Invocations.Should().ContainSingle();
        CurrentPath.Should().Be(FormPath(id));
    }

    [Theory]
    [InlineData(null)]
    [InlineData(TicketId)]
    public async Task GoodSave_OpensTheTicket_WithoutAsking(int? id)
    {
        Answer(leave: false);
        var cut = RenderForm(id);
        Fill(cut);

        Save(cut, id);

        await cut.WaitForAssertionAsync(() => _api.Writes.Should().Be(1));
        await cut.WaitForAssertionAsync(() => CurrentPath.Should().Be(string.Create(CultureInfo.InvariantCulture, $"/tickets/{TicketId}")));
        _dialog.Invocations.Should().BeEmpty();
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

    private static string FormPath(int? id) =>
        id is null ? "/tickets/new" : string.Create(CultureInfo.InvariantCulture, $"/tickets/{id}/edit");

    private static IRenderedComponent<MudTextField<string>> Box(IRenderedComponent<TicketEdit> cut, string label) =>
        cut.FindComponents<MudTextField<string>>().Single(box => box.Instance.Label == label);

    private static void Type(IRenderedComponent<TicketEdit> cut, string label, string text) =>
        Box(cut, label).Find("input, textarea").Change(text);

    private void Answer(bool leave) => _dialog
        .Setup(d => d.ConfirmAsync(It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<bool>()))
        .ReturnsAsync(leave);

    private void Fill(IRenderedComponent<TicketEdit> cut)
    {
        Type(cut, L["Field.Title"].Value, "Typed");
        // template:begin description
        Type(cut, L["Field.Description"].Value, "Typed");
        // template:end description
    }

    private void Save(IRenderedComponent<TicketEdit> cut, int? id)
    {
        var label = id is null ? L["Button.Create"].Value : L["Button.Save"].Value;
        cut.FindAll("button").Single(b => b.TextContent.Trim() == label).Click();
    }

    private Task Leave(IRenderedComponent<TicketEdit> cut) => cut.InvokeAsync(() => Nav.NavigateTo(Elsewhere));

    private IRenderedComponent<TicketEdit> RenderForm(int? id)
    {
        Nav.NavigateTo(FormPath(id));
        var cut = RenderUnderTest<TicketEdit>(parameters => parameters.Add(page => page.Id, id));
        cut.WaitForAssertion(() => cut.FindComponents<MudTextField<string>>().Should().NotBeEmpty());
        return cut;
    }

    /// <summary>
    /// Stands in for the API host: a read and a good write answer the one ticket, and
    /// <see cref="WriteAnswer"/> makes every write fail instead.
    /// </summary>
    private sealed class FakeTicketApi : HttpMessageHandler
    {
        private int _writes;

        public HttpStatusCode WriteAnswer { get; set; } = HttpStatusCode.OK;

        public int Writes => Volatile.Read(ref _writes);

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            var status = HttpStatusCode.OK;
            if (request.Method != HttpMethod.Get)
            {
                Interlocked.Increment(ref _writes);
                status = WriteAnswer;
            }

            var ticket = new TicketDTO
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

            var body = status == HttpStatusCode.OK ? JsonSerializer.Serialize(ticket, JsonSerializerOptions.Web) : "{}";
            return Task.FromResult(new HttpResponseMessage(status) { Content = new StringContent(body, Encoding.UTF8, "application/json") });
        }
    }
}
