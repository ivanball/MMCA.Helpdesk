namespace MMCA.Helpdesk.Architecture.Tests.Layering;

/// <summary>
/// Every module layer project on disk is declared in <see cref="HelpdeskArchitectureMap"/>, driven by
/// the shared <see cref="ArchitectureMapCompletenessTestsBase"/>. The shared rules read only the
/// assemblies the map declares, so a layer project the map leaves out is checked by no layering,
/// isolation or convention rule at all.
/// </summary>
public sealed class ArchitectureMapCompletenessTests : ArchitectureMapCompletenessTestsBase
{
    // template:begin signIn
    [Fact]
    public void TheIdentityModule_IsDeclaredWithItsFiveLayers()
    {
        Layer[] layers = [Layer.Shared, Layer.Domain, Layer.Application, Layer.Infrastructure, Layer.Api];

        layers.Where(layer => Map.For("Identity", layer) is null)
            .Should().BeEmpty("the Identity module ships Shared, Domain, Application, Infrastructure and API projects");
    }

    // template:end signIn
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    protected override string RepoRoot { get; } = ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx");
}
