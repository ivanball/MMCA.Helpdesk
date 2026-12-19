using Microsoft.Extensions.Configuration;
using MMCA.Common.Infrastructure.Persistence.Tenancy;
using MMCA.Common.Testing.Conformance;

namespace MMCA.Helpdesk.Architecture.Tests.Tenancy;

/// <summary>
/// The Web host's tenant resolution configuration, driven by the shared <see cref="TenantResolutionTestsBase"/>
/// and bound from the host's own <c>appsettings.json</c> <c>Tenancy</c> section, the same section
/// <c>AddMultiTenancy</c> binds, so no host is started. It pins the three ways a tenancy configuration fails
/// silently: header resolution without an explicit opt-in, the header tried before the signed claim, and a
/// probe path (<c>/health</c>, <c>/alive</c>) that would be rejected for carrying no tenant.
/// </summary>
public sealed class TenantResolutionTests : TenantResolutionTestsBase
{
    private static readonly string HostDirectory = Path.Combine(
        ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"),
        "Source",
        "Hosts",
        "MMCA.Helpdesk.Web");

    protected override TenancySettings Settings { get; } = BindHostSettings();

    /// <summary>
    /// Header resolution is deliberate here. This seed runs issuer-less, so no request carries a signed
    /// tenant claim, and the only caller of the API is the Blazor UI host, a server-side client that sets
    /// <c>X-Tenant-Id</c> itself from the host name the visitor used (<c>BrowserHostTenants</c>); the host
    /// also sets <c>TrustTenantHeader</c>.
    /// An app with a real issuer resolves the tenant from the claim, removes <c>Header</c> and the trust
    /// flag, and deletes this override (unless a gateway it controls sets the header).
    /// </summary>
    protected override bool AllowsHeaderResolution => true;

    // Without this fact, every base fact would pass against the framework defaults (tenancy off).
    [Fact]
    public void TheHostSettings_TurnTenancyOn() =>
        Settings.Enabled.Should().BeTrue("this seed is the framework's tenancy host, so its Web host turns Tenancy on");

    private static TenancySettings BindHostSettings()
    {
        const string baseFile = "appsettings.json";
        File.Exists(Path.Combine(HostDirectory, baseFile)).Should().BeTrue($"the Web host's settings are read from {HostDirectory}");

        var configuration = new ConfigurationBuilder().SetBasePath(HostDirectory).AddJsonFile(baseFile).Build();
        var settings = new TenancySettings();
        configuration.GetSection(TenancySettings.SectionName).Bind(settings);
        return settings;
    }
}
