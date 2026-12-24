using System.Globalization;
using System.Net;
using System.Net.Http.Json;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.Infrastructure.Notifications;
using MMCA.Common.Shared.Http;
using MMCA.Common.Testing.Fixtures;
using MMCA.Helpdesk.Integration.Tests.Infrastructure;
using MMCA.Helpdesk.Tickets.Shared.Tickets;

namespace MMCA.Helpdesk.Integration.Tests.Notifications;

/// <summary>
/// A live message stays in the tenant it was sent in, end to end: members of two tenants are connected
/// to the real notification hub, one changes the status of a ticket, and the message goes to the
/// requester's address in that tenant (<c>t:tenant:user</c>) and to nobody else. The message is sent
/// from the scope the event handler opens for itself, so this also proves that such a scope runs in
/// the tenant of the request that saved the change.
/// </summary>
/// <remarks>
/// After the change every connection is sent a closing message at its own address. What a connection
/// receives before it is all it was sent, so "received nothing" needs no waiting time, and its arrival
/// proves the address the connection listens on.
/// </remarks>
/// <param name="fixture">The booted host and its throwaway database, shared by the class.</param>
public sealed class LiveMessageTenantTests(HelpdeskIntegrationTestFixture fixture)
    : IntegrationTestBase<HelpdeskIntegrationTestFixture>(fixture), IClassFixture<HelpdeskIntegrationTestFixture>
{
    private const string ClosingTitle = "closing message of the test";

    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(30);

    [Fact]
    public async Task AStatusChange_ReachesTheRequester_AtTheirAddressInTheTenant()
    {
        const string title = "Raised by a member of the first tenant";
        using var callers = new ApiCallers(Fixture);
        var requester = await callers.RegisteredMemberAsync(HelpdeskIntegrationTestFixture.FirstTenant);
        var stranger = await callers.RegisteredMemberAsync(HelpdeskIntegrationTestFixture.SecondTenant);

        var (toRequester, toStranger) = await MessagesOfAStatusChangeAsync(requester, stranger, title, requester.UserId);

        toRequester.Should().ContainSingle("the requester is told once, at {0}", AddressOf(requester))
            .Which.Should().Contain(title).And.Contain(nameof(TicketStatus.Resolved));
        toStranger.Should().BeEmpty("a member of another tenant is told nothing");
    }

    [Fact]
    public async Task AStatusChange_NamingAUserOfAnotherTenant_DoesNotReachThatUser()
    {
        using var callers = new ApiCallers(Fixture);
        var member = await callers.RegisteredMemberAsync(HelpdeskIntegrationTestFixture.FirstTenant);
        var stranger = await callers.RegisteredMemberAsync(HelpdeskIntegrationTestFixture.SecondTenant);

        var (toMember, toStranger) = await MessagesOfAStatusChangeAsync(member, stranger, "Names a user of the other tenant", stranger.UserId);

        toStranger.Should().BeEmpty("the user id alone is no address: the message stays in the tenant of the ticket");
        toMember.Should().BeEmpty("the member is not the requester");
    }

    private static string AddressOf(ApiCaller caller) =>
        string.Create(CultureInfo.InvariantCulture, $"t:{caller.Tenant}:{caller.UserId}");

    /// <summary>
    /// Connects both people, lets the member raise a ticket and resolve it, and returns what each of
    /// them received.
    /// </summary>
    private async Task<(IReadOnlyList<string> ToMember, IReadOnlyList<string> ToStranger)> MessagesOfAStatusChangeAsync(
        ApiCaller member, ApiCaller stranger, string title, int requesterUserId)
    {
        using var patience = CancellationTokenSource.CreateLinkedTokenSource(TestContext.Current.CancellationToken);
        patience.CancelAfter(Patience);
        using var memberHub = await HubListener.ConnectAsync(Fixture.Services, member, patience.Token);
        using var strangerHub = await HubListener.ConnectAsync(Fixture.Services, stranger, patience.Token);

        await ResolveAsync(member, await CreateAsync(member, title, requesterUserId));

        var hub = Fixture.Services.GetRequiredService<IHubContext<NotificationHub>>();
        foreach (var address in new[] { AddressOf(member), AddressOf(stranger) })
        {
            await hub.Clients.User(address).SendAsync(NotificationHub.ReceiveNotificationMethod, ClosingTitle, string.Empty, patience.Token);
        }

        return (
            await memberHub.MessagesBeforeAsync(ClosingTitle, patience.Token),
            await strangerHub.MessagesBeforeAsync(ClosingTitle, patience.Token));
    }

    private static async Task<TicketDTO> CreateAsync(ApiCaller caller, string title, int requesterUserId)
    {
        using var response = await caller.SendAsync(HttpMethod.Post, "Tickets", new
        {
            Title = title,
            // template:begin description
            Description = "Created for the live message test",
            // template:end description
            RequesterUserId = requesterUserId,
        });

        response.StatusCode.Should().Be(HttpStatusCode.Created, "the member raises a ticket");
        var created = await response.Content.ReadFromJsonAsync<TicketDTO>();
        created.Should().NotBeNull();
        return created;
    }

    private static async Task ResolveAsync(ApiCaller caller, TicketDTO row)
    {
        using var request = caller.Request(HttpMethod.Put, string.Create(CultureInfo.InvariantCulture, $"Tickets/{row.Id}/status"));
        request.Content = JsonContent.Create(new ChangeTicketStatusRequest(TicketStatus.Resolved));
        request.Headers.Add(ConcurrencyETag.IfMatchHeaderName, ConcurrencyETag.Format(row.RowVersion));

        using var response = await caller.SendAsync(request);
        response.StatusCode.Should().Be(HttpStatusCode.OK, "the member resolves the ticket");
    }
}
