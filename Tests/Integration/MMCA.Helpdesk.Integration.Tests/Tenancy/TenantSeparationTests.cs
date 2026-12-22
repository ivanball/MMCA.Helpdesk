using System.Globalization;
using System.Net;
using System.Net.Http.Json;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.Http;
using MMCA.Common.Testing.Fixtures;
using MMCA.Helpdesk.Integration.Tests.Infrastructure;
using MMCA.Helpdesk.Tickets.Shared.Tickets;

namespace MMCA.Helpdesk.Integration.Tests.Tenancy;

/// <summary>
/// Tenant separation proved by behaviour, end to end: real HTTP requests into the real API host, real
/// SQL Server underneath, and both tenants in ONE database (see
/// <see cref="HelpdeskIntegrationTestFixture"/>), so nothing but the framework's tenant filter and save
/// interceptor stands between their rows. Each tenant creates a row; each lists only its own; reading,
/// updating or deleting the other tenant's row answers not found; and the owner reads its row back
/// unchanged. With the tenant filter switched off, the listing alone already fails.
/// template:begin signIn
/// <para>
/// Each tenant is a member signed in to it (<see cref="ApiCallers"/>), whose calls carry only the
/// bearer token: the host resolves the tenant from the token's tenant claim.
/// </para>
/// template:end signIn
/// </summary>
/// <param name="fixture">The booted host and its throwaway database, shared by the class.</param>
public sealed class TenantSeparationTests(HelpdeskIntegrationTestFixture fixture)
    : IntegrationTestBase<HelpdeskIntegrationTestFixture>(fixture), IClassFixture<HelpdeskIntegrationTestFixture>
{
    // template:begin signInSwap
    private const string FirstTenant = HelpdeskIntegrationTestFixture.FirstTenant;

    private const string SecondTenant = HelpdeskIntegrationTestFixture.SecondTenant;

    [Fact]
    public async Task TwoTenants_NeverSeeChangeOrRemove_EachOthersRows()
    {
        using var callers = new ApiCallers(Fixture);
        var first = await callers.RegisteredMemberAsync(FirstTenant);
        var second = await callers.RegisteredMemberAsync(SecondTenant);

        var firstRow = await CreateAsync(first, "Raised by the first tenant");
        var secondRow = await CreateAsync(second, "Raised by the second tenant");

        (await ListIdsAsync(first)).Should().Equal([firstRow.Id], "the first tenant lists its own row and nothing else");
        (await ListIdsAsync(second)).Should().Equal([secondRow.Id], "the second tenant lists its own row and nothing else");

        using (var read = await first.SendAsync(HttpMethod.Get, RowPath(secondRow.Id) + "/details"))
        {
            read.StatusCode.Should().Be(HttpStatusCode.NotFound, "another tenant's row is invisible, not forbidden");
        }

        // The precondition is the row's own CURRENT version, so the only reason left to refuse the
        // write is whose row it is.
        using (var update = first.Request(HttpMethod.Put, RowPath(secondRow.Id)))
        {
            update.Content = JsonContent.Create(new TicketUpdateRequest
            {
                Title = "Overwritten by the first tenant",
                // template:begin description
                Description = "Overwritten by the first tenant",
                // template:end description
            });
            update.Headers.Add(ConcurrencyETag.IfMatchHeaderName, ConcurrencyETag.Format(secondRow.RowVersion));

            using var updated = await first.SendAsync(update);
            updated.StatusCode.Should().Be(HttpStatusCode.NotFound, "a write to another tenant's row is refused as if the row did not exist");
        }

        using (var removed = await first.SendAsync(HttpMethod.Delete, RowPath(secondRow.Id)))
        {
            removed.StatusCode.Should().Be(HttpStatusCode.NotFound, "a delete of another tenant's row is refused as if the row did not exist");
        }

        var survivor = await ReadAsync(second, secondRow.Id);
        survivor.Title.Should().Be(secondRow.Title, "the refused update changed nothing");
        survivor.RowVersion.Should().Equal(secondRow.RowVersion, "the refused writes left the row untouched");
        (await ListIdsAsync(second)).Should().Equal([secondRow.Id], "the refused delete removed nothing");
    }

    private static string RowPath(TicketIdentifierType id) => string.Create(CultureInfo.InvariantCulture, $"Tickets/{id}");

    private static async Task<TicketDTO> CreateAsync(ApiCaller caller, string title)
    {
        using var response = await caller.SendAsync(HttpMethod.Post, "Tickets", new
        {
            Title = title,
            // template:begin description
            Description = "Created for the tenant separation test",
            // template:end description
            // template:begin owner
            RequesterUserId = caller.UserId,
            // template:end owner
        });

        response.StatusCode.Should().Be(HttpStatusCode.Created, "tenant {0} creates its own row", caller.Tenant);
        var created = await response.Content.ReadFromJsonAsync<TicketDTO>();
        created.Should().NotBeNull();
        return created;
    }

    private static async Task<TicketDTO> ReadAsync(ApiCaller caller, TicketIdentifierType id)
    {
        using var response = await caller.SendAsync(HttpMethod.Get, RowPath(id) + "/details");
        response.StatusCode.Should().Be(HttpStatusCode.OK, "tenant {0} reads its own row", caller.Tenant);
        var row = await response.Content.ReadFromJsonAsync<TicketDTO>();
        row.Should().NotBeNull();
        return row;
    }

    private static async Task<List<TicketIdentifierType>> ListIdsAsync(ApiCaller caller)
    {
        using var response = await caller.SendAsync(HttpMethod.Get, "Tickets/cursor?sortColumn=id&sortDirection=desc&pageSize=50");
        response.StatusCode.Should().Be(HttpStatusCode.OK, "tenant {0} lists its rows", caller.Tenant);
        var page = await response.Content.ReadFromJsonAsync<KeysetCollectionResult<TicketDTO>>();
        page.Should().NotBeNull();
        return [.. page.Items.Select(row => row.Id)];
    }
    // template:end signInSwap
}
