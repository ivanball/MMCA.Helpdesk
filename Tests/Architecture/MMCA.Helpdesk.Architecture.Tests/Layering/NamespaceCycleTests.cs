namespace MMCA.Helpdesk.Architecture.Tests.Layering;

/// <summary>
/// Namespace acyclicity inside every layer assembly of <see cref="HelpdeskArchitectureMap"/>, driven by the
/// shared <see cref="NamespaceCycleTestsBase"/>. A namespace cycle is the first sign that two folders have
/// grown into one unit that can no longer be read, tested or lifted into its own service apart, which is
/// the extraction promise this seed demonstrates. The rule walks every map layer, the framework layers
/// included, so the framework's one accepted tangle is allowed here exactly as MMCA.Common allows it.
/// </summary>
public sealed class NamespaceCycleTests : NamespaceCycleTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    /// <summary>
    /// Copied from MMCA.Common's own <c>NamespaceCycleTests</c>: inside <c>MMCA.Common.Infrastructure</c>,
    /// <c>root -&gt; Messaging -&gt; Persistence -&gt; root</c> is deliberate (the composition root binds the
    /// buses, the buses are the outbox transport, and the persistence base classes carry the data source
    /// attributes consumers annotate with). It is framework code this repo maps but does not own. The
    /// allowance covers only that whole component, so a module namespace joining it still fails.
    /// </summary>
    protected override IReadOnlyList<string> AllowedCycleNamespaces =>
    [
        "MMCA.Common.Infrastructure",
        "MMCA.Common.Infrastructure.Persistence",
        "MMCA.Common.Infrastructure.Messaging",
    ];
}
