using MMCA.Common.Application.Interfaces.Mapping;
using MMCA.Common.Application.UseCases.Contracts;
using MMCA.Common.Application.UseCases.Markers;
using MMCA.Common.Shared.Abstractions;
using MMCA.Helpdesk.Tickets.Domain.Tickets;
using MMCA.Helpdesk.Tickets.Shared.Tickets;

namespace MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.Create;

/// <summary>
/// Command/request to open a new ticket. Used directly as the command (validated by the pipeline's
/// Validating decorator via <see cref="TicketCreateRequestValidator"/>); implements
/// <see cref="ICacheInvalidating{TEntity}"/> over <see cref="Ticket"/> so cached ticket reads are
/// evicted after a successful create; and implements <see cref="ITransactional"/> so the ticket insert
/// and the <c>TicketOpenedIntegrationEvent</c> that <see cref="CreateTicketHandler"/> publishes (its
/// outbox row, when an outbox is on) commit or roll back together, with the event dispatched only
/// after that commit.
/// </summary>
[AuthorizationNotRequired("No permission beyond the tenant: every caller the endpoint admits (a signed-in one wherever the app has sign-in) may run this, and the tenant filter scopes the rows it reaches. Implement IRequiresPermission to narrow it to a role.")]
public record class TicketCreateRequest : ICreateRequest, ICommand<Result<TicketDTO>>, ICacheInvalidating<Ticket>, ITransactional
{
    public required string Title { get; init; }
    // template:begin description
    public required string Description { get; init; }
    // template:end description
    // template:begin owner
    public required int RequesterUserId { get; init; }
    // template:end owner
}
