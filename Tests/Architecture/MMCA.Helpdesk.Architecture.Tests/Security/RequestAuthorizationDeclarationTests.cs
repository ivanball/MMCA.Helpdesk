using MMCA.Common.Application.UseCases.Crud;
using MMCA.Helpdesk.Tickets.Domain.Tickets;
using MMCA.Helpdesk.Tickets.Shared.Tickets;

namespace MMCA.Helpdesk.Architecture.Tests.Security;

/// <summary>
/// Runs the shared request authorization rule (<see cref="RequestAuthorizationDeclarationTestsBase"/>,
/// STRIDE-E-001) over every module assembly: each concrete command and query implements
/// <c>IRequiresPermission</c> or carries <c>[AuthorizationNotRequired("reason")]</c>. The authorization
/// decorators gate only the first, so an undeclared request runs for any caller on every hop that
/// reaches it, not only HTTP.
/// </summary>
/// <remarks>
/// This seed ships without an Identity issuer, so no caller can hold a permission and every module
/// request says why it is open. Adding Identity (BUILD-BY-HAND Phase 8) is the moment to move each one
/// to <c>IRequiresPermission</c>, together with the controller's switch to <c>[Authorize]</c>.
/// </remarks>
public sealed class RequestAuthorizationDeclarationTests : RequestAuthorizationDeclarationTestsBase
{
    protected override IReadOnlyCollection<Assembly> TargetAssemblies { get; } =
        [.. new HelpdeskArchitectureMap().Layers.Where(layer => layer.Module.Length > 0).Select(layer => layer.Assembly).Distinct()];

    // The framework's generic update command, closed over the module's types by AddEntityCrud: the scan
    // finds it through the handler that closes it, and the module cannot annotate a framework type. It is
    // open for the same issuer-less reason as every module request.
    protected override IReadOnlyCollection<string> ReviewedUndeclaredRequests { get; } =
        [typeof(UpdateEntityCommand<Ticket, TicketUpdateRequest, TicketIdentifierType>).FullName!];

    // TicketCreateRequest, DeleteTicketCommand and GetTicketByIdQuery: the requests every scaffold shape
    // keeps (the optional module axes remove the others). The scan finds a request by its result-type
    // marker or through the handler that serves it.
    protected override int MinimumScannedRequests => 3;
}
