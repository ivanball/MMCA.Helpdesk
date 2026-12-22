using System.Text.RegularExpressions;
using Microsoft.Extensions.Configuration;

namespace MMCA.Helpdesk.Architecture.Tests.Messaging;

/// <summary>
/// A broker host must set <c>Application:Namespace</c>: it prefixes every topic, and
/// <c>AddBrokerMessaging</c> refuses to start a broker host without it. The value reaches the API host
/// wherever a broker does, in one of two places, and either satisfies this test: the API host's base
/// <c>appsettings.json</c> (every environment at once), or BOTH the local stack (the AppHost gives the
/// API host <c>Application__Namespace</c>) and the deploy recipe (<c>infra/main.bicep</c> gives the
/// API app the same setting). Neither the provider nor the namespace is read from here at run time;
/// this only proves the setting is supplied.
/// </summary>
public sealed partial class BrokerNamespaceTests
{
    private const string EnvironmentName = "Application__Namespace";

    private static readonly string RepoRoot = ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx");

    [Fact]
    public void ApplicationNamespace_ReachesTheApiHost_WhereverABrokerRuns()
    {
        var inBaseSettings = !string.IsNullOrWhiteSpace(ApiHostBaseSettings()["Application:Namespace"]);

        var appHost = AppHostCode();
        var web = ApiHostResource.Match(appHost);
        var inLocalStack = web.Success && appHost.Split(';').Any(statement =>
            statement.Contains($"\"{EnvironmentName}\"", StringComparison.Ordinal)
            && Regex.IsMatch(
                statement,
                $@"^\s*({Regex.Escape(web.Groups["name"].Value)}\b|var\s+{Regex.Escape(web.Groups["name"].Value)}\s*=)",
                RegexOptions.None,
                TimeSpan.FromSeconds(1)));

        var recipe = RecipeFile();
        var inRecipe = recipe is not null && File.ReadAllText(recipe).Contains(EnvironmentName, StringComparison.Ordinal);

        var inLocalStackAndRecipe = inLocalStack && inRecipe;
        (inBaseSettings || inLocalStackAndRecipe).Should().BeTrue(
            "Application:Namespace must reach the API host wherever a broker runs: in its base appsettings.json, or both from the AppHost "
            + "(WithEnvironment(\"{0}\", ...) on the web resource) and from the deploy recipe ({1}). Found: base settings {2}, AppHost {3}, recipe {4}",
            EnvironmentName,
            recipe ?? "no infra/main.bicep",
            inBaseSettings,
            inLocalStack,
            inRecipe);
    }

    private static IConfiguration ApiHostBaseSettings()
    {
        var file = Path.Combine(RepoRoot, "Source", "Hosts", BrokerHostComposition.HostAssemblyName, "appsettings.json");
        File.Exists(file).Should().BeTrue($"the API host's base settings are read from {file}");
        return new ConfigurationBuilder().AddJsonFile(file, optional: false, reloadOnChange: false).Build();
    }

    private static string AppHostCode()
    {
        var hosting = Path.Combine(RepoRoot, "Source", "Hosting");
        var appHost = Directory.Exists(hosting)
            ? Directory.GetFiles(hosting, "Program.cs", SearchOption.AllDirectories)
                .SingleOrDefault(path => Path.GetFileName(Path.GetDirectoryName(path))!.EndsWith(".AppHost", StringComparison.Ordinal))
            : null;
        appHost.Should().NotBeNull("a broker runs in the local stack, so the solution has an AppHost under {0}", hosting);

        var text = File.ReadAllText(appHost!);
        return LineNote.Replace(BlockNote.Replace(text, string.Empty), string.Empty);
    }

    // A generated app keeps its recipe at infra/main.bicep; this repository keeps the same file in the
    // template overlay it is staged from.
    private static string? RecipeFile() =>
        new[]
        {
            Path.Combine(RepoRoot, "infra", "main.bicep"),
            Path.Combine(RepoRoot, "build", "templates", "overlay", "mmca-app", "infra", "main.bicep"),
        }.FirstOrDefault(File.Exists);

    [GeneratedRegex(@"var\s+(?<name>\w+)\s*=\s*builder\.AddDotnetProject\(\s*""web""", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex ApiHostResource { get; }

    [GeneratedRegex(@"/\*.*?\*/", RegexOptions.Singleline, matchTimeoutMilliseconds: 1000)]
    private static partial Regex BlockNote { get; }

    [GeneratedRegex(@"//[^\r\n]*", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex LineNote { get; }
}
