using System.Text.RegularExpressions;

namespace MMCA.Helpdesk.Architecture.Tests.Hosting;

/// <summary>
/// Pins the sign-in secrets of a local run in the AppHost, read from its source text so no orchestrator
/// starts: the web host signs access tokens with HS256 from a key that is a generated, persisted secret
/// parameter, and the first administrator's password is a SECOND generated secret parameter. The
/// template:begin tenancySwap
/// administrator's email and name come from the AppHost's own configuration (its user secrets) and fall
/// back to example values, and the tenant (<c>acme</c>) is a plain value. Neither secret is a literal.
/// template:end tenancySwap
/// </summary>
/// <remarks>
/// A solution scaffolded without an orchestration project has no AppHost to read, so the facts skip
/// with that reason there.
/// </remarks>
public sealed partial class AppHostSignInSecretsTests
{
    [Fact]
    public void AppHost_HandsTheWebHost_ATokenKey_FromAGeneratedSecretParameter()
    {
        var source = AppHostSource();

        var parameter = EnvironmentValue(source, "Jwt__SecretForKey");

        GeneratedSecretParameter(source, parameter).Should().NotBeNull(
            "the token key '{0}' must be a generated secret parameter persisted to user secrets, so it survives a restart and is never typed by hand",
            parameter);
    }

    [Fact]
    public void AppHost_TokenKeyParameter_GeneratesBase64SafeCharacters()
    {
        // HS256 reads Jwt:SecretForKey as Base64. Letters and digits only (Special = false) keep the
        // generated value inside the Base64 alphabet; 44 characters decode to the 32 bytes HS256 needs.
        var source = AppHostSource();
        var definition = GeneratedSecretParameter(source, EnvironmentValue(source, "Jwt__SecretForKey"));

        definition.Should().NotBeNull();
        definition.Should().MatchRegex(@"Special\s*=\s*false", "a special character is not Base64, and the host would refuse the key at start-up");
        var minLength = MinLength.Match(definition!);
        minLength.Success.Should().BeTrue("the generated key states its length");
        var length = int.Parse(minLength.Groups["n"].Value, System.Globalization.CultureInfo.InvariantCulture);
        length.Should().BeGreaterThanOrEqualTo(44);
        (length % 4).Should().Be(0, "Base64 text without padding decodes only in whole groups of four characters");
    }

    [Fact]
    public void AppHost_SetsTheSigningAlgorithmToHs256()
    {
        var source = AppHostSource();

        source.Should().MatchRegex(
            @"WithEnvironment\(\s*""Jwt__SigningAlgorithm""\s*,\s*""HS256""\s*\)",
            "the framework defaults to RS256, which needs a key pair; a one-host local run signs with the generated shared key");
    }

    [Fact]
    public void AppHost_HandsTheFirstAdministratorPassword_FromASecondGeneratedSecretParameter()
    {
        var source = AppHostSource();

        var password = EnvironmentValue(source, "FirstAdministrator__Password");
        var tokenKey = EnvironmentValue(source, "Jwt__SecretForKey");

        GeneratedSecretParameter(source, password).Should().NotBeNull(
            "the first administrator's password '{0}' must be a generated, persisted secret parameter, never a literal",
            password);
        password.Should().NotBe(tokenKey, "the password and the token key are two secrets, so neither reveals the other");
    }

    [Theory]
    // template:begin tenancySwap
    [InlineData("FirstAdministrator__Email", "FirstAdministrator:Email", "admin@acme.example")]
    [InlineData("FirstAdministrator__Name", "FirstAdministrator:Name", "Acme Administrator")]
    // template:end tenancySwap
    public void AppHost_ReadsTheFirstAdministrator_FromItsConfiguration_WithAnExampleFallback(string key, string setting, string fallback)
    {
        var value = EnvironmentExpression(AppHostSource(), key);

        // The fallback is the first text after the setting's name, whichever way the read is written.
        value.Should().MatchRegex(
            $@"\bbuilder\.Configuration\b[^"";]*""{Regex.Escape(setting)}""[^"";]*""{Regex.Escape(fallback)}""",
            "{0} is the developer's own when they set {1} in the AppHost's user secrets, and '{2}' when nobody did",
            key,
            setting,
            fallback);
    }

    [Theory]
    [InlineData("FirstAdministrator__Email")]
    [InlineData("FirstAdministrator__Name")]
    public void AppHost_NeverAsksFor_TheFirstAdministratorsEmailOrName(string key) =>
        EnvironmentExpression(AppHostSource(), key).Should().NotContain(
            "AddParameter",
            "{0} is no secret, and a parameter without a value stops the start until somebody types one",
            key);

    [Fact]
    public void AppHost_NeverReadsTheFirstAdministratorPassword_FromAPlainSetting() =>
        AppHostSource().Should().NotMatchRegex(
            @"\bConfiguration\b[^"";]*""(FirstAdministrator[:_]+Password|FirstAdministrator)""",
            "the password comes from the generated secret parameter alone, so no setting can hold it or replace it");

    // template:begin tenancy
    [Fact]
    public void AppHost_CreatesTheFirstAdministrator_InTheAcmeTenant() =>
        AppHostSource().Should().MatchRegex(
            @"WithEnvironment\(\s*""FirstAdministrator__Tenant""\s*,\s*""acme""\s*\)",
            "the seeded administrator belongs to the tenant a local browser on localhost resolves to");

    // template:end tenancy
    [Fact]
    public void AppHost_RoutesTheIdentityDataSource() =>
        AppHostSource().Should().MatchRegex(
            @"WithSQLServerDataSource\(\s*\w+\s*,\s*""Identity""\s*\)",
            "the Identity module owns its own data source, so the web host needs its connection like the other module's");

    [Fact]
    public void AppHost_HoldsNoLiteralTokenKeyOrPassword()
    {
        var source = AppHostSource();

        foreach (var key in new[] { "Jwt__SecretForKey", "Jwt__RsaPrivateKeyPem", "FirstAdministrator__Password" })
        {
            Regex.IsMatch(source, $@"""{key}""\s*,\s*""", RegexOptions.None, TimeSpan.FromSeconds(1))
                .Should().BeFalse("{0} is a secret and never a literal in source", key);
        }
    }

    private static string EnvironmentValue(string source, string key)
    {
        var match = Regex.Match(
            source,
            $@"WithEnvironment\(\s*""{Regex.Escape(key)}""\s*,\s*(?<value>[^)]+)\)",
            RegexOptions.None,
            TimeSpan.FromSeconds(1));
        match.Success.Should().BeTrue("the web host must receive {0} from the AppHost", key);
        return match.Groups["value"].Value.Trim();
    }

    // The whole expression the web host receives, its own parentheses included, with a local variable
    // replaced by what it was declared as.
    private static string EnvironmentExpression(string source, string key)
    {
        var match = Regex.Match(
            source,
            $@"WithEnvironment\(\s*""{Regex.Escape(key)}""\s*,\s*(?<value>(?:[^()]|\((?<open>)|\)(?<-open>))+?)(?(open)(?!))\)",
            RegexOptions.None,
            TimeSpan.FromSeconds(1));
        match.Success.Should().BeTrue("the web host must receive {0} from the AppHost", key);
        var value = match.Groups["value"].Value.Trim();

        var declaration = Regex.Match(
            source,
            $@"\b(?:var|string)\s+{Regex.Escape(value)}\s*=\s*(?<definition>[^;]+);",
            RegexOptions.None,
            TimeSpan.FromSeconds(1));
        return declaration.Success ? declaration.Groups["definition"].Value.Trim() : value;
    }

    private static string? GeneratedSecretParameter(string source, string parameter)
    {
        var match = Regex.Match(
            source,
            $@"var\s+{Regex.Escape(parameter)}\s*=\s*builder\.AddParameter\((?<definition>[^;]*new\s+GenerateParameterDefault[^;]*secret:\s*true[^;]*persist:\s*true[^;]*)\)\s*;",
            RegexOptions.Singleline,
            TimeSpan.FromSeconds(1));
        return match.Success ? match.Groups["definition"].Value : null;
    }

    private static string AppHostSource()
    {
        var hosting = Path.Combine(ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosting");
        var appHost = Directory.Exists(hosting)
            ? Directory.GetFiles(hosting, "Program.cs", SearchOption.AllDirectories)
                .SingleOrDefault(path => Path.GetFileName(Path.GetDirectoryName(path))!.EndsWith(".AppHost", StringComparison.Ordinal))
            : null;

        Assert.SkipWhen(appHost is null, "This solution has no AppHost (scaffolded without orchestration), so there is no local sign-in secret to hand out.");

        return File.ReadAllText(appHost!);
    }

    [GeneratedRegex(@"MinLength\s*=\s*(?<n>\d+)", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex MinLength { get; }
}
