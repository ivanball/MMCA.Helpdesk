using System.Text.RegularExpressions;
using MMCA.Common.Infrastructure.Messaging.OriginSigning;

namespace MMCA.Helpdesk.Architecture.Tests.Hosting;

/// <summary>
/// Pins origin signing (MMCA.Common 1.343.0) in the AppHost, read from its source text so no
/// template:begin tenancySwap
/// orchestrator starts: the web host drains outbox and internal-command rows whose restored user and
/// tenant are only trustworthy when signed, so a local run hands it a key, the id of that key and the
/// template:end tenancySwap
/// Enforce mode, and the key comes from a generated, persisted secret parameter rather than a literal.
/// </summary>
/// <remarks>
/// A solution scaffolded without an orchestration project has no AppHost to read, so the facts skip
/// with that reason there.
/// </remarks>
public sealed partial class AppHostOriginSigningTests
{
    // The environment form of the section the framework binds (MessageBus:OriginSigning).
    private static readonly string EnvironmentPrefix = OriginSigningSettings.SectionName.Replace(":", "__", StringComparison.Ordinal);

    [Fact]
    public void AppHost_HandsTheWebHost_ASigningKey_FromAGeneratedSecretParameter()
    {
        var source = AppHostSource();

        var keyLine = KeyEnvironmentLine.Match(source);
        keyLine.Success.Should().BeTrue(
            "the web host signs and verifies origins only when {0}__Keys__<id> reaches it; the AppHost sets none",
            EnvironmentPrefix);
        keyLine.Groups["value"].Value.Should().NotStartWith(
            "\"",
            "a signing key is a secret and never a literal in source; pass the generated parameter");

        var parameter = keyLine.Groups["value"].Value;
        Regex.IsMatch(
            source,
            $@"var\s+{Regex.Escape(parameter)}\s*=\s*builder\.AddParameter\([^;]*new\s+GenerateParameterDefault[^;]*secret:\s*true[^;]*persist:\s*true",
            RegexOptions.Singleline,
            TimeSpan.FromSeconds(1))
            .Should().BeTrue(
                "the key '{0}' must be a generated secret parameter persisted to user secrets, so it survives a restart and is never typed by hand",
                parameter);
    }

    [Fact]
    public void AppHost_NamesTheCurrentKey_AndEnforces()
    {
        var source = AppHostSource();
        var keyId = KeyEnvironmentLine.Match(source).Groups["id"].Value;

        source.Should().Contain(
            $"\"{EnvironmentPrefix}__CurrentKeyId\", \"{keyId}\"",
            "the configured key signs only when CurrentKeyId names it; startup validation refuses a key set with no current key");
        source.Should().Contain(
            $"\"{EnvironmentPrefix}__Mode\", \"{nameof(OriginSigningMode.Enforce)}\"",
            "a local run exercises the mode a deployment ships, so a mismatched key fails here first");
    }

    private static string AppHostSource()
    {
        var hosting = Path.Combine(ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosting");
        var appHost = Directory.Exists(hosting)
            ? Directory.GetFiles(hosting, "Program.cs", SearchOption.AllDirectories)
                .SingleOrDefault(path => Path.GetFileName(Path.GetDirectoryName(path))!.EndsWith(".AppHost", StringComparison.Ordinal))
            : null;

        Assert.SkipWhen(appHost is null, "This solution has no AppHost (scaffolded without orchestration), so there is no local signing key to hand out.");

        return File.ReadAllText(appHost!);
    }

    [GeneratedRegex(@"""MessageBus__OriginSigning__Keys__(?<id>[A-Za-z0-9_-]+)"",\s*(?<value>[^)]+)\)", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex KeyEnvironmentLine { get; }
}
