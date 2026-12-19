using Microsoft.Extensions.Configuration;
using MMCA.Common.Infrastructure.Persistence.Tenancy;
using MMCA.Common.UI.Web.Services;

namespace MMCA.Helpdesk.Architecture.Tests.Tenancy;

/// <summary>
/// The address list the UI host names tenants from, read from the same <c>appsettings.json</c> plus
/// <c>appsettings.Development.json</c> layering the host applies, so no host is started. In
/// Development <c>localhost</c> stands for one sample tenant and <c>globex.localhost</c> for the other,
/// so both tenants of the multi-tenancy demo browse side by side. The sample tenants are the ones the
/// API host's own <c>Tenancy:Tenants</c> section declares: a tenant the list names that the API does
/// not know would be refused on every call, and a sample tenant the list leaves out could not be
/// browsed at all.
/// </summary>
/// <remarks>
/// Also pins that the retired <c>Api:TenantId</c> setting is gone from every settings file of both hosts
/// and from the orchestration host, so nothing still hands the UI host a fixed tenant.
/// </remarks>
public sealed class BrowserHostTenantSettingsTests
{
    private static readonly string RepoRoot = ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx");

    private static readonly string UiHostDirectory = Path.Combine(RepoRoot, "Source", "Hosts", "UI", "MMCA.Helpdesk.UI.Web");

    private static readonly string ApiHostDirectory = Path.Combine(RepoRoot, "Source", "Hosts", "MMCA.Helpdesk.Web");

    private static readonly string[] DevelopmentHosts = ["localhost", "globex.localhost"];

    [Fact]
    public void Development_ListsLocalhostAndGlobexLocalhost_AndNoOtherAddress()
    {
        var hosts = DevelopmentList().Hosts.Select(entry => entry.Host).ToList();

        hosts.Should().BeEquivalentTo(
            DevelopmentHosts,
            "in Development each sample tenant has its own local address, browsed side by side on one port");
        hosts.Should().OnlyHaveUniqueItems("an address stands for one tenant only");
    }

    [Fact]
    public void Development_NamesEachSampleTenantOfTheApi_ExactlyOnce()
    {
        var apiTenants = ApiTenants();
        var listed = DevelopmentList().Hosts.Select(entry => entry.Tenant).ToList();

        apiTenants.Should().HaveCount(2, "the multi-tenancy demo has one pooled and one dedicated sample tenant");
        listed.Should().OnlyHaveUniqueItems("each sample tenant has its own address, so the two never share one");
        listed.Should().BeEquivalentTo(
            apiTenants,
            "every tenant the UI names must be one the API knows (Tenancy:Tenants in {0}), and every sample tenant must be browsable",
            ApiHostDirectory);
    }

    [Fact]
    public void RetiredTenantSetting_IsInNoSettingsFile_OfEitherHost()
    {
        var offenders = new[] { UiHostDirectory, ApiHostDirectory }
            .SelectMany(directory => Directory.GetFiles(directory, "appsettings*.json"))
            .Where(path => new ConfigurationBuilder().AddJsonFile(path).Build()["Api:TenantId"] is not null)
            .ToList();

        offenders.Should().BeEmpty("the UI host names the tenant from the visitor's address; Api:TenantId is retired");
    }

    // template:begin aspire
    [Fact]
    public void RetiredTenantSetting_IsNotHandedOut_ByTheAppHost()
    {
        var hosting = Path.Combine(RepoRoot, "Source", "Hosting");
        var appHost = Directory.Exists(hosting)
            ? Directory.GetFiles(hosting, "Program.cs", SearchOption.AllDirectories)
                .SingleOrDefault(path => Path.GetFileName(Path.GetDirectoryName(path))!.EndsWith(".AppHost", StringComparison.Ordinal))
            : null;

        Assert.SkipWhen(appHost is null, "This solution has no AppHost (scaffolded without orchestration).");

        var source = File.ReadAllText(appHost!);
        source.Should().NotContain("Api__TenantId", "the AppHost no longer hands the UI a fixed tenant");
        source.Should().NotContain("Api:TenantId", "the AppHost no longer hands the UI a fixed tenant");
    }

    // template:end aspire
    private static BrowserHostTenantSettings DevelopmentList()
    {
        const string developmentFile = "appsettings.Development.json";
        File.Exists(Path.Combine(UiHostDirectory, developmentFile)).Should().BeTrue(
            $"the UI host's Development settings are read from {UiHostDirectory}");

        var configuration = new ConfigurationBuilder()
            .SetBasePath(UiHostDirectory)
            .AddJsonFile("appsettings.json")
            .AddJsonFile(developmentFile)
            .Build();
        var settings = new BrowserHostTenantSettings();
        configuration.GetSection(BrowserHostTenantSettings.SectionName).Bind(settings);
        return settings;
    }

    private static List<string> ApiTenants()
    {
        // The Development layering, the one the UI list above is paired with.
        var configuration = new ConfigurationBuilder()
            .SetBasePath(ApiHostDirectory)
            .AddJsonFile("appsettings.json")
            .AddJsonFile("appsettings.Development.json", optional: true)
            .Build();
        var settings = new TenancySettings();
        configuration.GetSection(TenancySettings.SectionName).Bind(settings);
        return [.. settings.Tenants.Keys];
    }
}
