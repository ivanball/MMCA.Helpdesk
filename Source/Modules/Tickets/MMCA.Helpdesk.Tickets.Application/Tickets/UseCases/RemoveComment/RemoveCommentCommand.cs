using MMCA.Common.Application.UseCases.Contracts;
using MMCA.Common.Application.UseCases.Markers;
using MMCA.Common.Shared.Abstractions;
using MMCA.Helpdesk.Tickets.Domain.Tickets;
using MMCA.Helpdesk.Tickets.Shared.Tickets;

namespace MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.RemoveComment;

/// <summary>
/// Command to remove (soft-delete) a comment from a ticket.
/// </summary>
[AuthorizationNotRequired("Issuer-less seed: no Identity module grants permissions, so the endpoint is [AllowAnonymous] and any caller may run this. Implement IRequiresPermission once an issuer is added (BUILD-BY-HAND Phase 8).")]
public sealed record RemoveCommentCommand(
    TicketIdentifierType TicketId,
    TicketCommentId CommentId) : ICommand<Result>, ICacheInvalidating<Ticket>;
