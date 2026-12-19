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
/// </summary>
/// <param name="fixture">The booted host and its throwaway database, shared by the class.</param>
public sealed class TenantSeparationTests(HelpdeskIntegrationTestFixture fixture)
    : IntegrationTestBase<HelpdeskIntegrationTestFixture>(fixture), IClassFixture<HelpdeskIntegrationTestFixture>
{
    /// <summary>The header the issuer-less host resolves the tenant from (Tenancy:HeaderName).</summary>
    private const string TenantHeader = "X-Tenant-Id";

    private const string FirstTenant = HelpdeskIntegrationTestFixture.FirstTenant;

    private const string SecondTenant = HelpdeskIntegrationTestFixture.SecondTenant;

    [Fact]
    public async Task TwoTenants_NeverSeeChangeOrRemove_EachOthersRows()
    {
        var firstRow = await CreateAsync(FirstTenant, "Raised by the first tenant");
        var secondRow = await CreateAsync(SecondTenant, "Raised by the second tenant");

        (await ListIdsAsync(FirstTenant)).Should().Equal([firstRow.Id], "the first tenant lists its own row and nothing else");
        (await ListIdsAsync(SecondTenant)).Should().Equal([secondRow.Id], "the second tenant lists its own row and nothing else");

        using (var read = await SendAsync(FirstTenant, HttpMethod.Get, RowPath(secondRow.Id) + "/details"))
        {
            read.StatusCode.Should().Be(HttpStatusCode.NotFound, "another tenant's row is invisible, not forbidden");
        }

        // The precondition is the row's own CURRENT version, so the only reason left to refuse the
        // write is whose row it is.
        using (var update = Request(FirstTenant, HttpMethod.Put, RowPath(secondRow.Id)))
        {
            update.Content = JsonContent.Create(new TicketUpdateRequest
            {
                Title = "Overwritten by the first tenant",
                // template:begin description
                Description = "Overwritten by the first tenant",
                // template:end description
            });
            update.Headers.Add(ConcurrencyETag.IfMatchHeaderName, ConcurrencyETag.Format(secondRow.RowVersion));

            using var updated = await Client.SendAsync(update);
            updated.StatusCode.Should().Be(HttpStatusCode.NotFound, "a write to another tenant's row is refused as if the row did not exist");
        }

        using (var removed = await SendAsync(FirstTenant, HttpMethod.Delete, RowPath(secondRow.Id)))
        {
            removed.StatusCode.Should().Be(HttpStatusCode.NotFound, "a delete of another tenant's row is refused as if the row did not exist");
        }

        var survivor = await ReadAsync(SecondTenant, secondRow.Id);
        survivor.Title.Should().Be(secondRow.Title, "the refused update changed nothing");
        survivor.RowVersion.Should().Equal(secondRow.RowVersion, "the refused writes left the row untouched");
        (await ListIdsAsync(SecondTenant)).Should().Equal([secondRow.Id], "the refused delete removed nothing");
    }

    private static string RowPath(TicketIdentifierType id) => string.Create(CultureInfo.InvariantCulture, $"Tickets/{id}");

    private static HttpRequestMessage Request(string tenant, HttpMethod method, string path)
    {
        var request = new HttpRequestMessage(method, new Uri(path, UriKind.Relative));
        request.Headers.Add(TenantHeader, tenant);
        return request;
    }

    private async Task<HttpResponseMessage> SendAsync(string tenant, HttpMethod method, string path)
    {
        using var request = Request(tenant, method, path);
        return await Client.SendAsync(request);
    }

    private async Task<TicketDTO> CreateAsync(string tenant, string title)
    {
        using var request = Request(tenant, HttpMethod.Post, "Tickets");
        request.Content = JsonContent.Create(new
        {
            Title = title,
            // template:begin description
            Description = "Created for the tenant separation test",
            // template:end description
            // template:begin owner
            RequesterUserId = 1,
            // template:end owner
        });

        using var response = await Client.SendAsync(request);
        response.StatusCode.Should().Be(HttpStatusCode.Created, "tenant {0} creates its own row", tenant);
        var created = await response.Content.ReadFromJsonAsync<TicketDTO>();
        created.Should().NotBeNull();
        return created;
    }

    private async Task<TicketDTO> ReadAsync(string tenant, TicketIdentifierType id)
    {
        using var response = await SendAsync(tenant, HttpMethod.Get, RowPath(id) + "/details");
        response.StatusCode.Should().Be(HttpStatusCode.OK, "tenant {0} reads its own row", tenant);
        var row = await response.Content.ReadFromJsonAsync<TicketDTO>();
        row.Should().NotBeNull();
        return row;
    }

    private async Task<List<TicketIdentifierType>> ListIdsAsync(string tenant)
    {
        using var response = await SendAsync(tenant, HttpMethod.Get, "Tickets/cursor?sortColumn=id&sortDirection=desc&pageSize=50");
        response.StatusCode.Should().Be(HttpStatusCode.OK, "tenant {0} lists its rows", tenant);
        var page = await response.Content.ReadFromJsonAsync<KeysetCollectionResult<TicketDTO>>();
        page.Should().NotBeNull();
        return [.. page.Items.Select(row => row.Id)];
    }
}
