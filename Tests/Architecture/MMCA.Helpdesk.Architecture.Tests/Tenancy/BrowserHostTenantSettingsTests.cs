using Microsoft.Extensions.Configuration;
using MMCA.Common.UI.Web.Services;

namespace MMCA.Helpdesk.Architecture.Tests.Tenancy;

/// <summary>
/// The address list the UI host names tenants from (<c>BrowserHostTenants:Hosts</c>). The framework's
/// facts hold it to the tenants the API host declares, each once, and keep the retired
/// <c>Api:TenantId</c> out of both hosts and the orchestration host. The fact here pins the local
/// addresses themselves, so the sample tenants browse side by side in Development.
/// </summary>
public sealed class BrowserHostTenantSettingsTests : BrowserHostTenantSettingsTestsBase
{
    // The local addresses are an engine fact, like the tenants the API declares: localhost for the
    // pooled tenant in every shape, plus globex.localhost where the API also declares the dedicated
    // tenant. The sqlite shape declares one tenant, so dropping the region leaves localhost alone there;
    // stage.ps1 injects the postgresql branch beside it.
    private static readonly string[] DevelopmentHosts =
    [
        "localhost",
        // template:begin sqlserver
        "globex.localhost",
        // template:end sqlserver
    ];

    protected override string RepoRoot => ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx");

    protected override string BrowserHost => "Source/Hosts/UI/MMCA.Helpdesk.UI.Web";

    protected override string ApiHost => "Source/Hosts/MMCA.Helpdesk.Web";

    [Fact]
    public void Development_ListsExactlyTheLocalAddresses_OfThisShape()
    {
        var settings = new BrowserHostTenantSettings();
        new ConfigurationBuilder()
            .SetBasePath(Path.Combine(RepoRoot, BrowserHost))
            .AddJsonFile("appsettings.json")
            .AddJsonFile("appsettings.Development.json")
            .Build()
            .GetSection(BrowserHostTenantSettings.SectionName)
            .Bind(settings);
        var hosts = settings.Hosts.Select(entry => entry.Host).ToList();

        hosts.Should().BeEquivalentTo(
            DevelopmentHosts,
            "in Development each sample tenant has its own local address, browsed side by side on one port, and no other address is listed");
        hosts.Should().OnlyHaveUniqueItems("an address stands for one tenant only");
    }
}
