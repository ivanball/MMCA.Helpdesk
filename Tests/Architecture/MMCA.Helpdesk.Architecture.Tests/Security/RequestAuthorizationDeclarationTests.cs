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

    // TicketCreateRequest, DeleteTicketCommand and GetTicketByIdQuery: the requests every scaffold shape
    // keeps (the optional module axes remove the others). The scan sees only requests that declare their
    // result type (ICommand<TResult> or IQuery<TResult>), which is why every module request does.
    protected override int MinimumScannedRequests => 3;
}
