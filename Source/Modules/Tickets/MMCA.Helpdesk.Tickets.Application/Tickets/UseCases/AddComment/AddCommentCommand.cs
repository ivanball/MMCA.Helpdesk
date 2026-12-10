using MMCA.Common.Application.UseCases.Contracts;
using MMCA.Common.Application.UseCases.Markers;
using MMCA.Common.Shared.Abstractions;
using MMCA.Helpdesk.Tickets.Domain.Tickets;
using MMCA.Helpdesk.Tickets.Shared.Tickets;

namespace MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.AddComment;

/// <summary>
/// Command to append a comment to an existing ticket. Implements
/// <see cref="ICacheInvalidating{TEntity}"/> over <see cref="Ticket"/> so cached ticket reads are
/// evicted after a successful add.
/// </summary>
[AuthorizationNotRequired("Issuer-less seed: no Identity module grants permissions, so the endpoint is [AllowAnonymous] and any caller may run this. Implement IRequiresPermission once an issuer is added (BUILD-BY-HAND Phase 8).")]
public sealed record AddCommentCommand(TicketIdentifierType TicketId, string Body, int AuthorUserId)
    : ICommand<Result<TicketCommentDTO>>, ICacheInvalidating<Ticket>;
