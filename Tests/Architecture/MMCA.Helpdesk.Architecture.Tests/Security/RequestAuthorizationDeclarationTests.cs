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
    private const string FrameworkNamespacePrefix = "MMCA.Common.";

    protected override IReadOnlyCollection<Assembly> TargetAssemblies { get; } =
        [.. new HelpdeskArchitectureMap().Layers.Where(layer => layer.Module.Length > 0).Select(layer => layer.Assembly).Distinct()];

    // The framework's generic commands a module closes over its own types (the update command, when a
    // module keeps a hand-written update handler): the scan finds them through that handler, and no
    // module can annotate a framework type. They are open for the same issuer-less reason as every
    // module request. Reviewed by namespace rather than by name, so a module added later with
    // add-module.ps1 or mmca-module is covered without an edit here; module-declared requests still
    // have to declare.
    protected override IReadOnlyCollection<string> ReviewedUndeclaredRequests =>
        [.. UndeclaredRequests().Where(name => name.StartsWith(FrameworkNamespacePrefix, StringComparison.Ordinal))];

    // TicketCreateRequest, DeleteTicketCommand and GetTicketByIdQuery: the requests every scaffold shape
    // keeps (the optional module axes remove the others). The scan finds a request by its result-type
    // marker or through the handler that serves it.
    protected override int MinimumScannedRequests => 3;
}
