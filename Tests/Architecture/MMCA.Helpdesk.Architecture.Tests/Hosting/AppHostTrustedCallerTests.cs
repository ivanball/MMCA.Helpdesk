using System.Text.RegularExpressions;
using MMCA.Common.API.RateLimiting;
using MMCA.Common.Aspire.Gateway;

namespace MMCA.Helpdesk.Architecture.Tests.Hosting;

/// <summary>
/// Pins the trusted-caller secret in the AppHost, read from its source text so no orchestrator starts:
/// the API meters anonymous requests per client address and the UI host calls it from one address for
/// every visitor, so the API counts those calls per visitor only when both hosts hold the SAME secret,
/// each under the key its own framework settings bind, and the secret comes from a generated,
/// persisted parameter rather than a literal.
/// </summary>
/// <remarks>
/// The environment names are derived from the framework's settings types, so a renamed section or
/// property fails here instead of silently leaving every visitor in one window. A solution scaffolded
/// without an orchestration project has no AppHost to read, so the facts skip with that reason there.
/// </remarks>
public sealed class AppHostTrustedCallerTests
{
    private static readonly string ApiVariable =
        $"{RateLimitingSettings.SectionName}__{nameof(RateLimitingSettings.TrustedCallerSecret)}";

    private static readonly string UiVariable =
        $"{GatewayRateLimitingSettings.SectionName}__{nameof(GatewayRateLimitingSettings.TrustedCallerSecret)}";

    [Fact]
    public void AppHost_HandsTheApiAndTheUi_TheSameGeneratedSecret()
    {
        var source = AppHostSource();

        var apiValue = EnvironmentValue(source, ApiVariable);
        var uiValue = EnvironmentValue(source, UiVariable);

        apiValue.Should().NotBeNull("the API believes a forwarded visitor only when {0} reaches it", ApiVariable);
        uiValue.Should().NotBeNull("the UI host presents the secret only when {0} reaches it", UiVariable);
        uiValue.Should().Be(apiValue, "the API compares the value the UI presents with its own, so both must be one parameter");
        apiValue.Should().NotStartWith("\"", "a shared secret is never a literal in source; pass the generated parameter");

        Regex.IsMatch(
            source,
            $@"var\s+{Regex.Escape(apiValue!)}\s*=\s*builder\.AddParameter\([^;]*new\s+GenerateParameterDefault[^;]*secret:\s*true[^;]*persist:\s*true",
            RegexOptions.Singleline,
            TimeSpan.FromSeconds(1))
            .Should().BeTrue(
                "the secret '{0}' must be a generated secret parameter persisted to user secrets, so it survives a restart and is never typed by hand",
                apiValue);
    }

    [Fact]
    public void AppHost_GivesEachHost_TheKeyItsOwnSettingsBind()
    {
        var source = AppHostSource();
        var uiResource = source.IndexOf("AddDotnetProject(\"ui\"", StringComparison.Ordinal);

        uiResource.Should().BePositive("the AppHost declares the Blazor UI resource");
        source.IndexOf($"\"{ApiVariable}\"", StringComparison.Ordinal).Should().BeLessThan(
            uiResource,
            "the API's key belongs on the web resource, which is declared before the UI");
        source.IndexOf($"\"{UiVariable}\"", StringComparison.Ordinal).Should().BeGreaterThan(
            uiResource,
            "the UI's key belongs on the ui resource; on the API it would bind nothing");
    }

    private static string? EnvironmentValue(string source, string variable)
    {
        var match = Regex.Match(
            source,
            $@"""{Regex.Escape(variable)}"",\s*(?<value>[^)]+)\)",
            RegexOptions.None,
            TimeSpan.FromSeconds(1));
        return match.Success ? match.Groups["value"].Value.Trim() : null;
    }

    private static string AppHostSource()
    {
        var hosting = Path.Combine(ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosting");
        var appHost = Directory.Exists(hosting)
            ? Directory.GetFiles(hosting, "Program.cs", SearchOption.AllDirectories)
                .SingleOrDefault(path => Path.GetFileName(Path.GetDirectoryName(path))!.EndsWith(".AppHost", StringComparison.Ordinal))
            : null;

        Assert.SkipWhen(appHost is null, "This solution has no AppHost (scaffolded without orchestration), so there is no local secret to hand out.");

        return File.ReadAllText(appHost!);
    }
}
