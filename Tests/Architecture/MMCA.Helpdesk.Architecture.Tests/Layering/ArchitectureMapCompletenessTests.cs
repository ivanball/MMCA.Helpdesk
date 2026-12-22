namespace MMCA.Helpdesk.Architecture.Tests.Layering;

/// <summary>
/// Every module layer project on disk is declared in <see cref="HelpdeskArchitectureMap"/>. The shared
/// rules read only the assemblies the map declares, so a layer project the map leaves out is checked
/// by no layering, isolation or convention rule at all. The cross-module reference rule already fails
/// on a module folder the map does not name; this closes the same gap one level down, per layer.
/// </summary>
public sealed class ArchitectureMapCompletenessTests
{
    private static readonly Dictionary<string, Layer> LayerBySuffix = new(StringComparer.Ordinal)
    {
        ["Shared"] = Layer.Shared,
        ["Domain"] = Layer.Domain,
        ["Application"] = Layer.Application,
        ["Infrastructure"] = Layer.Infrastructure,
        ["API"] = Layer.Api,
        ["UI"] = Layer.Ui,
        ["Grpc"] = Layer.Grpc,
        ["Contracts"] = Layer.Contracts,
    };

    private readonly HelpdeskArchitectureMap _map = new();

    [Fact]
    public void EveryModuleLayerProjectOnDisk_IsDeclaredInTheMap()
    {
        var projects = ModuleLayerProjects().ToList();
        projects.Should().NotBeEmpty("the scan must find the module projects under Source/Modules");

        var missing = projects
            .Where(project => _map.For(project.Module, project.Layer)?.GetName().Name != project.AssemblyName)
            .Select(project => $"{project.AssemblyName} ({project.Module}, {project.Layer})")
            .ToList();

        missing.Should().BeEmpty(
            "a layer project the map does not declare escapes every architecture rule; add it to HelpdeskArchitectureMap: {0}",
            string.Join("; ", missing));
    }

    // template:begin signIn
    [Fact]
    public void TheIdentityModule_IsDeclaredWithItsFiveLayers()
    {
        Layer[] layers = [Layer.Shared, Layer.Domain, Layer.Application, Layer.Infrastructure, Layer.Api];

        layers.Where(layer => _map.For("Identity", layer) is null)
            .Should().BeEmpty("the Identity module ships Shared, Domain, Application, Infrastructure and API projects");
    }

    // template:end signIn
    private IEnumerable<(string Module, Layer Layer, string AssemblyName)> ModuleLayerProjects()
    {
        var modules = Path.Combine(ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Modules");
        foreach (var moduleDirectory in Directory.GetDirectories(modules))
        {
            var module = Path.GetFileName(moduleDirectory);
            foreach (var projectDirectory in Directory.GetDirectories(moduleDirectory))
            {
                var name = Path.GetFileName(projectDirectory);
                var prefix = $"{_map.RepoToken}.{module}.";
                if (!name.StartsWith(prefix, StringComparison.Ordinal)
                    || !File.Exists(Path.Combine(projectDirectory, name + ".csproj"))
                    || !LayerBySuffix.TryGetValue(name[prefix.Length..], out var layer))
                {
                    continue;
                }

                yield return (module, layer, name);
            }
        }
    }
}
