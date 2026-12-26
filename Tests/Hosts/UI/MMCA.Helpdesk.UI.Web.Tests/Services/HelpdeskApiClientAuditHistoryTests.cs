using System.Net;
using System.Text;
using AwesomeAssertions;
using MMCA.Common.Shared.Auditing;
using MMCA.Helpdesk.UI.Web.Services;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Services;

/// <summary>
/// The typed client's audit history read, judged by the request the API host receives: the seed's one
/// history endpoint, the paging values, and <c>order=OldestFirst</c> only when oldest first is asked
/// for (newest first is the endpoint's default and sends no order at all).
/// </summary>
public sealed class HelpdeskApiClientAuditHistoryTests
{
    [Theory]
    [InlineData(AuditHistoryOrder.OldestFirst, "/Admin/AuditHistory/Ticket/5?page=2&pageSize=10&order=OldestFirst")]
    [InlineData(AuditHistoryOrder.NewestFirst, "/Admin/AuditHistory/Ticket/5?page=2&pageSize=10")]
    public async Task GetPageAsync_IssuesTheHistoryRequest_ForTheAskedOrder(AuditHistoryOrder order, string expected)
    {
        using var handler = new RecordingHandler();
        using var http = new HttpClient(handler, disposeHandler: false) { BaseAddress = new Uri("http://api.test/") };
        var client = new HelpdeskApiClient(http);

        var result = await client.GetPageAsync("Admin/AuditHistory", "Ticket", "5", 2, 10, order, TestContext.Current.CancellationToken);

        result.IsSuccess.Should().BeTrue();
        var request = handler.Requests.Should().ContainSingle().Subject;
        request.Method.Should().Be(HttpMethod.Get);
        request.PathAndQuery.Should().Be(expected);
    }

    // template:begin status
    /// <summary>
    /// A conditional write is repeated by the resilience handler when its answer is lost, so it
    /// carries the key that lets the API recognize the repeat. Two writes never share one.
    /// </summary>
    [Fact]
    public async Task AConditionalWrite_SendsItsOwnIdempotencyKey()
    {
        using var handler = new RecordingHandler();
        using var http = new HttpClient(handler, disposeHandler: false) { BaseAddress = new Uri("http://api.test/") };
        var client = new HelpdeskApiClient(http);

        await client.ChangeTicketStatusAsync(5, default, [7], TestContext.Current.CancellationToken);
        await client.ChangeTicketStatusAsync(5, default, [7], TestContext.Current.CancellationToken);

        handler.Requests.Select(request => request.IdempotencyKey).Should().HaveCount(2).And.OnlyHaveUniqueItems().And.NotContainNulls();
    }

    // template:end status
    /// <summary>Stands in for the API host: records each request and answers an empty page.</summary>
    private sealed class RecordingHandler : HttpMessageHandler
    {
        private readonly List<(HttpMethod Method, string PathAndQuery, string? IdempotencyKey)> _requests = [];

        public IReadOnlyList<(HttpMethod Method, string PathAndQuery, string? IdempotencyKey)> Requests => _requests;

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            _requests.Add((request.Method, request.RequestUri!.PathAndQuery, request.Headers.TryGetValues("Idempotency-Key", out var keys) ? keys.Single() : null));
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent("[]", Encoding.UTF8, "application/json"),
            });
        }
    }
}
