using MMCA.Common.Domain.DomainEvents;
using MMCA.Common.Domain.Enums;

namespace MMCA.Helpdesk.Tickets.Domain.Tickets.DomainEvents;

/// <summary>
/// Domain event raised when a <c>Ticket</c> is opened, mutated, or deleted. Captured into the
/// outbox by <c>ApplicationDbContext.SaveChangesAsync</c> and dispatched after commit.
/// template:begin notificationsExampleSwap
/// <para>
/// The three trailing members are set only when the STATUS changed (<c>Ticket.ChangeStatus</c>), so a
/// handler can tell the requester without reading the ticket back; every other change leaves them
/// null. They are plain values, so the event survives the outbox's JSON round trip unchanged.
/// </para>
/// </summary>
/// <param name="State">The lifecycle state change (Added, Updated, or Deleted).</param>
/// <param name="TicketId">The affected ticket's identifier.</param>
/// <param name="NewStatus">The name of the status the ticket moved to, or null when its status did not change.</param>
/// <param name="RequesterUserId">The user id of the ticket's requester, set with <paramref name="NewStatus"/>.</param>
/// <param name="Title">The ticket's title when its status changed, set with <paramref name="NewStatus"/>.</param>
public sealed record class TicketChanged(
    DomainEntityState State,
    TicketIdentifierType TicketId,
    string? NewStatus = null,
    int? RequesterUserId = null,
    string? Title = null)
    // template:end notificationsExampleSwap
    : EntityChangedEvent<TicketIdentifierType>(State, TicketId);
