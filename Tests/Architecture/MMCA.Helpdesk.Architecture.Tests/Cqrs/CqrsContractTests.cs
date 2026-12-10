namespace MMCA.Helpdesk.Architecture.Tests.Cqrs;

/// <summary>
/// CQRS contract gate, driven by the shared <see cref="CqrsContractTestsBase"/>: every command or query
/// that declares its result type through a contract marker (<c>ICommand&lt;TResult&gt;</c>,
/// <c>IQuery&lt;TResult&gt;</c>, and so every <c>IInternalCommand</c>) is handled by a handler of the
/// same kind returning exactly that type. The internal-command dispatcher resolves
/// <c>ICommandHandler&lt;TCommand, Result&gt;</c> at run time, so a mismatch would otherwise surface
/// only when the command is drained.
/// </summary>
public sealed class CqrsContractTests : CqrsContractTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    /// <summary>
    /// The scan finds 3 marked requests in the framework assemblies the map registers plus every module
    /// command and query, which declare their result type so the request authorization rule reads them
    /// too. The floor is those 3 plus the module requests every scaffold shape keeps (create, delete and
    /// get-by-id), so it needs no template region. Finding fewer means the map lost an assembly and the
    /// contract rule reads nothing.
    /// </summary>
    protected override int MinimumContracts => 6;
}
