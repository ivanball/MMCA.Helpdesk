// template:begin child
using System.Globalization;
// template:end child
using System.Net;
// template:begin child
using System.Net.Http.Json;
// template:end child
using MMCA.Common.Testing.Fixtures;
using MMCA.Helpdesk.Integration.Tests.Infrastructure;
// template:begin child
using MMCA.Helpdesk.Tickets.Shared.Tickets;

// template:end child
namespace MMCA.Helpdesk.Integration.Tests.Tickets;

/// <summary>
/// The Tickets API with sign-in, end to end against the real API host and real SQL Server: a member
/// who registered and signed in lists tickets with the bearer token, a visitor without one gets 401,
/// and the change history (<c>audit:view</c>) answers the seeded administrator but refuses a member.
/// template:begin child
/// A child a member adds is stored in that member's name, whatever account the body names.
/// template:end child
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

    // template:begin child
    [Fact]
    public async Task Member_AddingAChild_IsItsAuthor_WhateverTheBodyNames()
    {
        using var callers = new ApiCallers(Fixture);
        // template:begin tenancySwap
        var member = await callers.RegisteredMemberAsync(HelpdeskIntegrationTestFixture.FirstTenant);
        var someoneElse = await callers.RegisteredMemberAsync(HelpdeskIntegrationTestFixture.FirstTenant);

        // template:end tenancySwap
        using var opened = await member.SendAsync(HttpMethod.Post, "Tickets", new
        {
            Title = "Printer offline",
            // template:begin description
            Description = "The third-floor printer drops off the network.",
            // template:end description
            // template:begin owner
            RequesterUserId = member.UserId,
            // template:end owner
        });
        opened.StatusCode.Should().Be(HttpStatusCode.Created, "a signed-in member creates the row the child goes under");
        var row = await opened.Content.ReadFromJsonAsync<TicketDTO>();
        var rowPath = string.Create(CultureInfo.InvariantCulture, $"Tickets/{row!.Id}");

        using var added = await member.SendAsync(
            HttpMethod.Post,
            rowPath + "/comments",
            new { Body = "Looking into it.", AuthorUserId = someoneElse.UserId });

        added.StatusCode.Should().Be(HttpStatusCode.OK, "a body that names another author is accepted, and the name ignored");
        using var read = await member.SendAsync(HttpMethod.Get, rowPath + "/details");
        var stored = await read.Content.ReadFromJsonAsync<TicketDTO>();
        stored!.Comments.Should().ContainSingle().Which.AuthorUserId.Should().Be(
            member.UserId,
            "the author is the member who sent the request, not account {0}, which the body names",
            someoneElse.UserId);
    }

    // template:end child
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
