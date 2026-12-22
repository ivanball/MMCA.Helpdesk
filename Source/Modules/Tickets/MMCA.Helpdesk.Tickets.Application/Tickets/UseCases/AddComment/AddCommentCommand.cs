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
[AuthorizationNotRequired("No permission beyond the tenant: every caller the endpoint admits (a signed-in one wherever the app has sign-in) may run this, and the tenant filter scopes the rows it reaches. Implement IRequiresPermission to narrow it to a role.")]
public sealed record AddCommentCommand(TicketIdentifierType TicketId, string Body, int AuthorUserId)
    : ICommand<Result<TicketCommentDTO>>, ICacheInvalidating<Ticket>;
