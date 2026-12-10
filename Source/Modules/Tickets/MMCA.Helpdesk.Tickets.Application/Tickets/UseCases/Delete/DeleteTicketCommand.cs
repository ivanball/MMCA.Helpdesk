using MMCA.Common.Application.UseCases.Contracts;
using MMCA.Common.Application.UseCases.Markers;
using MMCA.Common.Shared.Abstractions;
using MMCA.Helpdesk.Tickets.Domain.Tickets;

namespace MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.Delete;

/// <summary>
/// Command to soft-delete a ticket (and cascade-soft-delete its children). Evicts cached reads on success.
/// </summary>
[AuthorizationNotRequired("Issuer-less seed: no Identity module grants permissions, so the endpoint is [AllowAnonymous] and any caller may run this. Implement IRequiresPermission once an issuer is added (BUILD-BY-HAND Phase 8).")]
public sealed record DeleteTicketCommand(TicketIdentifierType TicketId) : ICommand<Result>, ICacheInvalidating<Ticket>;
