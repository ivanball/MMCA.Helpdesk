using Microsoft.Extensions.Configuration;

namespace MMCA.Helpdesk.Architecture.Tests.Identity;

/// <summary>
/// The sign-in settings of the two hosts, read from their own folders under <c>Source/Hosts</c>:
/// the API host's <c>appsettings.json</c> names the token issuer and audience and switches the
/// Identity module on, and NO settings file under either host (every <c>appsettings*.json</c> and the
/// launch profiles) holds a value for the token signing key, the RSA private key or the first
/// administrator's password. Those come from user secrets, the AppHost's generated parameters or the
/// deployment's secret store.
/// </summary>
public sealed class SignInHostSettingsTests
{
    private static readonly string RepoRoot = ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx");

    private static readonly string ApiHostDirectory = Path.Combine(RepoRoot, "Source", "Hosts", "MMCA.Helpdesk.Web");

    private static readonly string[] HostDirectories =
    [
        ApiHostDirectory,
        Path.Combine(RepoRoot, "Source", "Hosts", "UI", "MMCA.Helpdesk.UI.Web"),
    ];

    private static readonly string[] SecretKeys = ["Jwt:SecretForKey", "Jwt:RsaPrivateKeyPem", "FirstAdministrator:Password"];

    [Fact]
    public void ApiHost_NamesTheTokenIssuerAndAudience()
    {
        var settings = ApiHostBaseSettings();

        settings["Jwt:Issuer"].Should().NotBeNullOrWhiteSpace("the tokens this host issues name it as their issuer");
        settings["Jwt:Audience"].Should().NotBeNullOrWhiteSpace("the tokens this host issues name the audience it accepts");
    }

    [Fact]
    public void ApiHost_SwitchesTheIdentityModuleOn() =>
        ApiHostBaseSettings().GetValue<bool>("Modules:Identity:Enabled").Should().BeTrue();

    [Fact]
    public void ApiHost_MigratesTheIdentityDataSource_FromItsOwnMigrationsProject()
    {
        const string project = "MMCA.Helpdesk.Migrations.SqlServer.Identity";

        ApiHostBaseSettings()["DataSources:Identity:SQLServerMigrationsAssembly"].Should().Be(
            project,
            "the Identity data source has its own migrations; without the setting the resolver falls back to the other module's assembly");
        File.Exists(Path.Combine(RepoRoot, "Source", "Hosting", project, project + ".csproj"))
            .Should().BeTrue("the Identity migrations live in their own project under Source/Hosting");
    }

    [Fact]
    public void ScannedSettingsFiles_IncludeBothHostsBaseFiles()
    {
        // Guard the guard: with no file read, the secret check below would pass without looking.
        var files = SettingsFiles().Select(path => Path.GetRelativePath(RepoRoot, path).Replace('\\', '/')).ToList();

        files.Should().Contain("Source/Hosts/MMCA.Helpdesk.Web/appsettings.json");
        files.Should().Contain("Source/Hosts/UI/MMCA.Helpdesk.UI.Web/appsettings.json");
    }

    [Fact]
    public void NoHostSettingsFile_HoldsAKeyOrPassword()
    {
        var offenders = new List<string>();
        foreach (var file in SettingsFiles())
        {
            var configuration = new ConfigurationBuilder().AddJsonFile(file, optional: false, reloadOnChange: false).Build();
            offenders.AddRange(SecretKeys
                .Where(key => !string.IsNullOrWhiteSpace(configuration[key]))
                .Select(key => $"{Path.GetRelativePath(RepoRoot, file)}: {key}"));
        }

        offenders.Should().BeEmpty("a signing key or a password in a committed settings file is a published secret: {0}", string.Join("; ", offenders));
    }

    [Fact]
    public void NoLaunchProfile_SetsAKeyOrPassword()
    {
        var offenders = new List<string>();
        foreach (var file in HostDirectories.Select(directory => Path.Combine(directory, "Properties", "launchSettings.json")).Where(File.Exists))
        {
            // Read through the configuration JSON reader, which tolerates the remarks a launch file may hold.
            var launch = new ConfigurationBuilder().AddJsonFile(file, optional: false, reloadOnChange: false).Build();
            foreach (var profile in launch.GetSection("profiles").GetChildren())
            {
                offenders.AddRange(profile.GetSection("environmentVariables").GetChildren()
                    .Where(variable => SecretKeys.Any(key => string.Equals(variable.Key, key.Replace(":", "__", StringComparison.Ordinal), StringComparison.OrdinalIgnoreCase))
                        && !string.IsNullOrWhiteSpace(variable.Value))
                    .Select(variable => $"{Path.GetRelativePath(RepoRoot, file)} ({profile.Key}): {variable.Key}"));
            }
        }

        offenders.Should().BeEmpty("a launch profile is committed too: {0}", string.Join("; ", offenders));
    }

    private static IConfiguration ApiHostBaseSettings()
    {
        var file = Path.Combine(ApiHostDirectory, "appsettings.json");
        File.Exists(file).Should().BeTrue($"the API host's settings are read from {ApiHostDirectory}");
        return new ConfigurationBuilder().AddJsonFile(file, optional: false, reloadOnChange: false).Build();
    }

    private static IEnumerable<string> SettingsFiles() =>
        HostDirectories
            .Where(Directory.Exists)
            .SelectMany(directory => Directory.GetFiles(directory, "appsettings*.json", SearchOption.TopDirectoryOnly))
            .Order(StringComparer.Ordinal);
}
