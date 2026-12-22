using System.Globalization;
using System.Net;
using System.Net.Http.Json;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.Http;
using MMCA.Common.Testing.Fixtures;
using MMCA.Helpdesk.Integration.Tests.Infrastructure;
using MMCA.Helpdesk.Tickets.Shared.Tickets;

namespace MMCA.Helpdesk.Integration.Tests.Tickets;

/// <summary>
/// One row of the first module, end to end against the real API host and real SQL Server: created,
/// found in the list, read back, updated under its current version, refused under a version it has
/// since moved past, and deleted, after which the list no longer holds it. Every shape of the
/// integration tier ships this class with the same story; only how a request is sent differs, and that
/// lives in the helpers at the end of the class.
/// </summary>
/// <param name="fixture">The booted host and its throwaway database, shared by the class.</param>
public sealed class TicketRoundTripTests(HelpdeskIntegrationTestFixture fixture)
    : IntegrationTestBase<HelpdeskIntegrationTestFixture>(fixture), IClassFixture<HelpdeskIntegrationTestFixture>
{
    private const string AsCreated = "Round trip, as created";

    private const string AsUpdated = "Round trip, as updated";

    [Fact]
    public async Task ARow_IsCreatedListedReadUpdatedAndDeleted()
    {
        var created = await CreateAsync(AsCreated);
        created.Id.Should().BePositive("the create answers with the row and the id the database gave it");
        created.Title.Should().Be(AsCreated, "the create answers with the row as it was stored");

        (await ListIdsAsync()).Should().Contain(created.Id, "the list holds the new row");
        (await ReadAsync(created.Id)).Title.Should().Be(AsCreated, "the read returns the row as it was created");

        using (var updated = await UpdateAsync(created.Id, AsUpdated, created.RowVersion))
        {
            updated.StatusCode.Should().Be(HttpStatusCode.OK, "an update under the row's current version is accepted");
        }

        (await ReadAsync(created.Id)).Title.Should().Be(AsUpdated, "the read shows the update");

        // The version the create answered with is the one the update above moved past.
        using (var stale = await UpdateAsync(created.Id, "Round trip, from a stale read", created.RowVersion))
        {
            stale.StatusCode.Should().Be(HttpStatusCode.PreconditionFailed, "an update under a version the row has moved past is refused as a failed precondition");
        }

        using (var removed = await SendAsync(HttpMethod.Delete, RowPath(created.Id)))
        {
            removed.StatusCode.Should().Be(HttpStatusCode.NoContent, "the delete succeeds");
        }

        (await ListIdsAsync()).Should().NotContain(created.Id, "the list no longer holds the deleted row");
    }

    private static string RowPath(TicketIdentifierType id) => string.Create(CultureInfo.InvariantCulture, $"Tickets/{id}");

    private async Task<TicketDTO> CreateAsync(string title)
    {
        using var response = await SendAsync(HttpMethod.Post, "Tickets", new
        {
            Title = title,
            // template:begin description
            Description = "Created for the round trip test",
            // template:end description
            // template:begin owner
            RequesterUserId = await RequesterUserIdAsync(),
            // template:end owner
        });

        response.StatusCode.Should().Be(HttpStatusCode.Created, "the create answers 201 with the row");
        var created = await response.Content.ReadFromJsonAsync<TicketDTO>();
        created.Should().NotBeNull();
        return created;
    }

    private Task<HttpResponseMessage> UpdateAsync(TicketIdentifierType id, string title, byte[] version)
    {
        var request = new TicketUpdateRequest
        {
            Title = title,
            // template:begin description
            Description = "Updated by the round trip test",
            // template:end description
        };

        return SendAsync(HttpMethod.Put, RowPath(id), request, version);
    }

    private async Task<TicketDTO> ReadAsync(TicketIdentifierType id)
    {
        using var response = await SendAsync(HttpMethod.Get, RowPath(id) + "/details");
        response.StatusCode.Should().Be(HttpStatusCode.OK, "the row reads back");
        var row = await response.Content.ReadFromJsonAsync<TicketDTO>();
        row.Should().NotBeNull();
        return row;
    }

    private async Task<List<TicketIdentifierType>> ListIdsAsync()
    {
        using var response = await SendAsync(HttpMethod.Get, "Tickets/cursor?sortColumn=id&sortDirection=desc&pageSize=50");
        response.StatusCode.Should().Be(HttpStatusCode.OK, "the rows list");
        var page = await response.Content.ReadFromJsonAsync<KeysetCollectionResult<TicketDTO>>();
        page.Should().NotBeNull();
        return [.. page.Items.Select(row => row.Id)];
    }

    // Every request of the story goes through here: the body as JSON, the version as If-Match.
    private async Task<HttpResponseMessage> SendAsync(HttpMethod method, string path, object? body = null, byte[]? version = null)
    {
        using var request = await RequestAsync(method, path);
        if (body is not null)
        {
            request.Content = JsonContent.Create(body, body.GetType());
        }

        if (version is not null)
        {
            request.Headers.Add(ConcurrencyETag.IfMatchHeaderName, ConcurrencyETag.Format(version));
        }

        return await Client.SendAsync(request, TestContext.Current.CancellationToken);
    }

    // template:begin signInSwap
    // How this shape sends a request: as a member who registered and signed in, named by the bearer
    // token alone. The member is registered on the first request and kept for the rest of the story;
    // only its token and id are used, since every request goes out through the test's own client.
    private ApiCaller? _member;

    // template:begin owner
    private async Task<int> RequesterUserIdAsync() => (await MemberAsync()).UserId;

    // template:end owner
    private async Task<HttpRequestMessage> RequestAsync(HttpMethod method, string path) => (await MemberAsync()).Request(method, path);

    private async Task<ApiCaller> MemberAsync()
    {
        if (_member is null)
        {
            using var callers = new ApiCallers(Fixture);
            // template:begin tenancySwap
            _member = await callers.RegisteredMemberAsync(HelpdeskIntegrationTestFixture.FirstTenant);
            // template:end tenancySwap
        }

        return _member;
    }
    // template:end signInSwap
}
