// template:begin child
using System.Collections.Concurrent;
// template:end child
using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Json;
// template:begin child
using System.Text.Json.Nodes;
// template:end child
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
/// The detail page's text boxes stop at the length the API accepts, so a user cannot type past the
/// limit and learn about it only from a rejected save. Each box is found by its label and judged by the
/// <c>maxlength</c> it renders.
/// template:begin child
/// The last test reads what the page posts for a new child entry, its author included.
/// template:end child
/// </summary>
public sealed class TicketDetailPageTests : BunitComponentTestBase
{
    private const int TicketId = 1;

    // template:begin child
    private const int ChildId = 7;

    // template:end child
    private readonly FakeTicketApi _api = new();
    private readonly HttpClient _http;

    public TicketDetailPageTests()
    {
        Services.AddSingleton(Mock.Of<IToastService>());
        Services.AddSingleton(Mock.Of<IAppDialogService>());
        _http = new HttpClient(_api, disposeHandler: false) { BaseAddress = new Uri("http://api.test/") };
        Services.AddSingleton(new HelpdeskApiClient(_http));

        // After every Services.Add call: SetRendererInfo freezes the service provider.
        SetRendererInfo(new RendererInfo("Server", isInteractive: true));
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

    private IStringLocalizer<TicketDetail> L => Services.GetRequiredService<IStringLocalizer<TicketDetail>>();

    [Fact]
    public void DetailsForm_CapsEachBox_AtTheLengthTheApiAccepts()
    {
        var cut = RenderLoaded();

        MaxLengths(cut, L["Field.Title"].Value).Should().Equal(Rendered(TicketDTO.TitleMaxLength));
        // template:begin description
        MaxLengths(cut, L["Field.Description"].Value).Should().Equal(Rendered(TicketDTO.DescriptionMaxLength));
        // template:end description
    }

    // template:begin child
    [Fact]
    public void ChildBoxes_CapTheBody_AtTheLengthTheApiAccepts()
    {
        var cut = RenderLoaded();

        // The add box is always on the page; the edit box appears once its button is pressed.
        cut.Find($"button[aria-label=\"{L["Aria.EditComment", ChildId].Value}\"]").Click();

        cut.WaitForAssertion(() => MaxLengths(cut, L["Field.Comment"].Value)
            .Should().Equal(Rendered(TicketCommentDTO.BodyMaxLength), Rendered(TicketCommentDTO.BodyMaxLength)));
    }

    // template:begin signInSwap
    [Fact]
    public void NewChild_IsPostedWithItsText_AndNamesNoAuthor()
    {
        var posted = PostNewChild("Tried tray 2");

        posted.Select(member => member.Key).Should().Equal(["body"], "the API takes the author from the sign-in, so the page sends the text alone");
        posted["body"]!.GetValue<string>().Should().Be("Tried tray 2");
    }

    // template:end signInSwap
    /// <summary>Types a new child entry, presses its button and returns the body the page posted.</summary>
    private JsonObject PostNewChild(string text)
    {
        var cut = RenderLoaded();
        var box = cut.FindComponents<MudTextField<string>>().Single(field => field.Instance.Label == L["Field.Comment"].Value);
        box.Find("input, textarea").Change(text);
        cut.FindAll("button").Single(button => button.TextContent.Trim() == L["Button.AddComment"].Value).Click();

        cut.WaitForAssertion(() => _api.Posted.Should().ContainSingle());
        return _api.Posted.Single();
    }

    // template:end child
    private static string Rendered(int maxLength) => maxLength.ToString(CultureInfo.InvariantCulture);

    private static List<string?> MaxLengths(IRenderedComponent<TicketDetail> cut, string label) =>
        cut.FindComponents<MudTextField<string>>()
            .Where(box => box.Instance.Label == label)
            .Select(box => box.Find("input, textarea").GetAttribute("maxlength"))
            .ToList();

    private IRenderedComponent<TicketDetail> RenderLoaded()
    {
        var cut = RenderUnderTest<TicketDetail>(parameters => parameters.Add(page => page.Id, TicketId));
        cut.WaitForAssertion(() => cut.FindComponents<MudTextField<string>>().Should().NotBeEmpty());
        return cut;
    }

    /// <summary>Stands in for the API host: every call answers the one ticket.</summary>
    private sealed class FakeTicketApi : HttpMessageHandler
    {
        // template:begin child
        /// <summary>Gets the body of every POST, in order.</summary>
        public ConcurrentQueue<JsonObject> Posted { get; } = [];

        private void Record(HttpContent body)
        {
            using var stream = body.ReadAsStream();
            Posted.Enqueue(JsonNode.Parse(stream)!.AsObject());
        }

        // template:end child
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            // template:begin child
            if (request.Method == HttpMethod.Post)
            {
                Record(request.Content!);
            }

            // template:end child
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
                // template:begin child
                Comments = [new TicketCommentDTO { Id = TicketCommentId.From(ChildId), Body = "Tried tray 1", AuthorUserId = 1 }],
                // template:end child
            };

            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(JsonSerializer.Serialize(ticket, JsonSerializerOptions.Web), Encoding.UTF8, "application/json"),
            });
        }
    }
}
