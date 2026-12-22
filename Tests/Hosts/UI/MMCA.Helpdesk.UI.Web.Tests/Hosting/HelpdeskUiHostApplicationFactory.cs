using Microsoft.AspNetCore.Hosting;
using MMCA.Common.Testing.Fixtures;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// Boots the real UI host in-process with the environment pinned to <c>Production</c>, which is where
/// the branches worth testing live (HSTS emission, the production exception handler). The host owns no
/// database and no broker: it reaches the API over HTTP, and nothing these tests request calls it, so
/// the boot needs no other service. Its own <c>appsettings.json</c> supplies the API address.
/// </summary>
/// template:begin tenancy
/// <remarks>
/// The host names the tenant from the visitor's host name and refuses to start with no
/// <c>BrowserHostTenants:Hosts</c> list. That list lives only in <c>appsettings.Development.json</c>,
/// because a deployment supplies its own, so this factory supplies the two sample addresses the way a
/// deployment does, as settings: <see cref="AcmeHost"/> is the host name the test server gives every
/// request.
/// </remarks>
/// template:end tenancy
public sealed class HelpdeskUiHostApplicationFactory : ProductionHostApplicationFactory<Program>
{
    // template:begin tenancy
    /// <summary>The host name that stands for the <see cref="AcmeTenant"/> tenant.</summary>
    internal const string AcmeHost = "localhost";

    /// <summary>The tenant <see cref="AcmeHost"/> stands for.</summary>
    internal const string AcmeTenant = "acme";

    /// <summary>The host name that stands for the <see cref="GlobexTenant"/> tenant.</summary>
    internal const string GlobexHost = "globex.localhost";

    /// <summary>The tenant <see cref="GlobexHost"/> stands for.</summary>
    internal const string GlobexTenant = "globex";

    // template:end tenancy
    /// <inheritdoc />
    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        ArgumentNullException.ThrowIfNull(builder);

        base.ConfigureWebHost(builder);
        // template:begin tenancy
        builder.UseSetting("BrowserHostTenants:Hosts:0:Host", AcmeHost);
        builder.UseSetting("BrowserHostTenants:Hosts:0:Tenant", AcmeTenant);
        builder.UseSetting("BrowserHostTenants:Hosts:1:Host", GlobexHost);
        builder.UseSetting("BrowserHostTenants:Hosts:1:Tenant", GlobexTenant);
        // template:end tenancy
    }
}
