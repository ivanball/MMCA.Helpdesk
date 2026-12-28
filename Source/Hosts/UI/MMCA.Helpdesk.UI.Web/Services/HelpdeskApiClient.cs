using System.Globalization;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.Auditing;
using MMCA.Common.Shared.Http;
using MMCA.Common.UI.Services.Api;
using MMCA.Common.UI.Services.Auditing;

namespace MMCA.Helpdesk.UI.Web.Services;

/// <summary>
/// Typed client for this application's REST API. Runs server-side (Blazor Server), so calls go directly
/// to the API host resolved by Aspire service discovery (no browser CORS).
/// <para>
/// It is one class in several files. This one holds what every module shares: the constructor, the
/// change-history read and the conditional-write helper. The calls of a module live in a file of their
/// own named after it, <c>HelpdeskApiClient.Tickets.cs</c> for the first one, so no file grows with the
/// number of modules.
/// </para>
/// <para>
/// Every method returns <see cref="Result"/> or <see cref="Result{T}"/> and throws nothing for a
/// server answer: the same contract MMCA.Common.UI's <c>EntityServiceBase</c> honors, built from the
/// same two framework pieces. <see cref="ProblemDetailsResultReader"/> turns the response into a
/// result, reading the RFC 9457 ProblemDetails body on a failure so the caller gets whatever
/// invariant the aggregate refused on rather than a bare status code.
/// <see cref="HttpResultExecutor"/> wraps the call so a fault with no response at all (connection
/// refused, DNS, a dropped socket, an HttpClient timeout) becomes a failure result too. The one
/// exception that still propagates is the caller's own <see cref="OperationCanceledException"/>.
/// </para>
/// <para>
/// Pages branch on the result with the ergonomics in <c>MMCA.Common.UI.Common</c>
/// (<c>TryGetValue</c>, <c>LocalizedErrorMessage</c>) instead of catching.
/// </para>
/// <para>
/// It is also this host's <see cref="IAuditHistoryUIService"/>, the client the framework's
/// template:begin tenancySwap
/// <c>AuditHistoryPanel</c> reads the audit-history endpoint through, so that read carries the same
/// tenant header and visitor forwarding as every other call (see <see cref="GetPageAsync"/>).
/// template:end tenancySwap
/// </para>
/// </summary>
public sealed partial class HelpdeskApiClient(HttpClient httpClient) : IAuditHistoryUIService
{
    /// <summary>
    /// Reads one page of an entity's recorded changes from the framework's audit-history endpoint
    /// (<c>AuditHistoryControllerBase</c>, mounted once per application by the module's
    /// <c>AuditHistoryController</c>): <c>{routePrefix}/{entityAlias}/{entityKey}?page=&amp;pageSize=</c>,
    /// with <c>&amp;order=OldestFirst</c> appended for <see cref="AuditHistoryOrder.OldestFirst"/>. The
    /// endpoint orders and pages; nothing here re-sorts what it answers.
    /// <para>
    /// The framework's own implementation (registered by <c>AddAuditHistoryUI</c>) reads a bearer
    /// token and the <c>"APIClient"</c> pipeline that <c>AddUIShared</c> builds. The typed client
    /// implements the interface itself instead, so the history read leaves through the same handlers
    /// template:begin tenancySwap
    /// as every other call: without the tenant header the API refuses it.
    /// template:end tenancySwap
    /// </para>
    /// </summary>
    /// <param name="routePrefix">The audit-history route prefix, <c>Admin/AuditHistory</c> in this app.</param>
    /// <param name="entityAlias">The audited entity's simple type name, for example the aggregate's.</param>
    /// <param name="entityKey">The entity's key as an invariant string.</param>
    /// <param name="page">The 1-based page number.</param>
    /// <param name="pageSize">The page size.</param>
    /// <param name="order">The order to ask the endpoint for; newest first sends no order value.</param>
    /// <param name="cancellationToken">Cancels the request.</param>
    /// <returns>The page's entries in the order the endpoint sent them, or a failure.</returns>
    public Task<Result<IReadOnlyList<AuditHistoryEntryDTO>>> GetPageAsync(
        string routePrefix,
        string entityAlias,
        string entityKey,
        int page,
        int pageSize,
        AuditHistoryOrder order = AuditHistoryOrder.NewestFirst,
        CancellationToken cancellationToken = default)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(routePrefix);
        ArgumentException.ThrowIfNullOrWhiteSpace(entityAlias);
        ArgumentException.ThrowIfNullOrWhiteSpace(entityKey);

        // Newest first is the endpoint's default, so it names nothing; an undefined value is a caller
        // bug rather than a server answer, and is refused before any request leaves.
        var orderQuery = order switch
        {
            AuditHistoryOrder.NewestFirst => string.Empty,
            AuditHistoryOrder.OldestFirst => "&order=" + nameof(AuditHistoryOrder.OldestFirst),
            _ => throw new ArgumentOutOfRangeException(nameof(order), order, "The audit history order is not a defined AuditHistoryOrder value."),
        };

        var url = string.Create(
            CultureInfo.InvariantCulture,
            $"{routePrefix.TrimEnd('/')}/{Uri.EscapeDataString(entityAlias)}/{Uri.EscapeDataString(entityKey)}?page={page}&pageSize={pageSize}{orderQuery}");

        return HttpResultExecutor.ExecuteAsync(
            async () =>
            {
                using var response = await httpClient
                    .GetAsync(new Uri(url, UriKind.Relative), cancellationToken)
                    .ConfigureAwait(false);

                return await ProblemDetailsResultReader
                    .ReadAsync<IReadOnlyList<AuditHistoryEntryDTO>>(response, cancellationToken: cancellationToken)
                    .ConfigureAwait(false);
            },
            cancellationToken);
    }

    /// <summary>
    /// Builds a conditional PUT: the caller's last-read concurrency token as the <c>If-Match</c> weak entity
    /// tag (<see cref="ConcurrencyETag"/>), and an idempotency key, so the API answers a repeat after a lost
    /// answer like the first try. Both are set per request, because calls share this typed client.
    /// </summary>
    /// <typeparam name="TBody">The request body's anonymous or declared type.</typeparam>
    /// <param name="relativeUrl">The endpoint, relative to the client's base address.</param>
    /// <param name="body">The payload to serialize.</param>
    /// <param name="rowVersion">The token the write is conditional on.</param>
    /// <returns>The request message, ready to send.</returns>
    private static HttpRequestMessage ConditionalPut<TBody>(string relativeUrl, TBody body, byte[] rowVersion)
    {
        var request = new HttpRequestMessage(HttpMethod.Put, new Uri(relativeUrl, UriKind.Relative))
        {
            Content = JsonContent.Create(body),
        };

        request.Headers.Add(ConcurrencyETag.IfMatchHeaderName, ConcurrencyETag.Format(rowVersion));
        request.Headers.Add(IdempotencyHeaders.IdempotencyKey, Guid.NewGuid().ToString("N"));
        return request;
    }
}
