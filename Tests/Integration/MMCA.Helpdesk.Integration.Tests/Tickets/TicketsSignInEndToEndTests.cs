using System.Net;
using MMCA.Common.Testing.Fixtures;
using MMCA.Helpdesk.Integration.Tests.Infrastructure;

namespace MMCA.Helpdesk.Integration.Tests.Tickets;

/// <summary>
/// The Tickets API with sign-in, end to end against the real API host and real SQL Server: a member
/// who registered and signed in lists tickets with the bearer token, a visitor without one gets 401,
/// and the change history (<c>audit:view</c>) answers the seeded administrator but refuses a member.
/// </summary>
/// <param name="fixture">The booted host and its throwaway databases, shared by the class.</param>
public sealed class TicketsSignInEndToEndTests(HelpdeskIntegrationTestFixture fixture)
    : IntegrationTestBase<HelpdeskIntegrationTestFixture>(fixture), IClassFixture<HelpdeskIntegrationTestFixture>
{
    private const string TicketHistoryPath = "Admin/AuditHistory/Ticket/1";

    [Fact]
    public async Task SignedInMember_ListsTickets_WithTheBearer()
    {
        using var callers = new ApiCallers(Fixture);
        // template:begin tenancySwap
        var registered = await callers.RegisteredMemberAsync(HelpdeskIntegrationTestFixture.FirstTenant);
        // template:end tenancySwap
        // template:begin tenancySwap
        var member = await callers.SignedInAsync(HelpdeskIntegrationTestFixture.FirstTenant, registered.Email!, registered.Password!);

        // template:end tenancySwap
        using var response = await member.SendAsync(HttpMethod.Get, "Tickets");

        // template:begin tenancySwap
        response.StatusCode.Should().Be(HttpStatusCode.OK, "a signed-in member lists the tickets of their tenant");
        // template:end tenancySwap
    }

    [Fact]
    public async Task Visitor_ListingTickets_Gets401()
    {
        using var callers = new ApiCallers(Fixture);

        // template:begin tenancySwap
        using var response = await callers.Visitor(HelpdeskIntegrationTestFixture.FirstTenant).SendAsync(HttpMethod.Get, "Tickets");

        // template:end tenancySwap
        response.StatusCode.Should().Be(HttpStatusCode.Unauthorized, "the ticket endpoints require a signed-in caller");
    }

    [Fact]
    public async Task Member_ReadingTheChangeHistory_Gets403()
    {
        using var callers = new ApiCallers(Fixture);
        // template:begin tenancySwap
        var member = await callers.RegisteredMemberAsync(HelpdeskIntegrationTestFixture.FirstTenant);

        // template:end tenancySwap
        using var response = await member.SendAsync(HttpMethod.Get, TicketHistoryPath);

        response.StatusCode.Should().Be(HttpStatusCode.Forbidden, "a member holds no audit:view");
    }

    [Fact]
    public async Task SeededAdministrator_ReadsTheChangeHistory()
    {
        using var callers = new ApiCallers(Fixture);
        var administrator = await callers.SeededAdministratorAsync();

        using var response = await administrator.SendAsync(HttpMethod.Get, TicketHistoryPath);

        response.StatusCode.Should().Be(HttpStatusCode.OK, "the Administrator role is granted audit:view");
    }

    [Fact]
    public async Task Visitor_ReadingTheChangeHistory_Gets401()
    {
        using var callers = new ApiCallers(Fixture);

        // template:begin tenancySwap
        using var response = await callers.Visitor(HelpdeskIntegrationTestFixture.FirstTenant).SendAsync(HttpMethod.Get, TicketHistoryPath);

        // template:end tenancySwap
        response.StatusCode.Should().Be(HttpStatusCode.Unauthorized, "the change history is no longer anonymous");
    }
}
