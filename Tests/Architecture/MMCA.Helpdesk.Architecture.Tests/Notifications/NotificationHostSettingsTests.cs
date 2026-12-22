using Microsoft.Extensions.Configuration;
// template:begin tenancy
using MMCA.Common.Application.Auth.Sessions;
using MMCA.Common.Infrastructure.Notifications.Push;
using MMCA.Common.Infrastructure.Persistence.Tenancy;
using MMCA.Helpdesk.Identity.Application.Users.Authentication;

// template:end tenancy
namespace MMCA.Helpdesk.Architecture.Tests.Notifications;

/// <summary>
/// The API host's live-message settings, read from its own <c>appsettings.json</c> under
/// <c>Source/Hosts</c>, so no host starts. <c>PushNotifications:Enabled</c> is on in the base file:
/// <c>MapNotificationHub</c> maps nothing while it is off, and every environment inherits it.
/// template:begin tenancy
/// <para>
/// The hub stays BEHIND the tenant gate here. An app on the same framework excludes the hub path from
/// tenant resolution because, on the framework it was built on, a signed-in person's token carried no
/// tenant claim and the hub client sends no tenant header, so a hub connection resolved no tenant and
/// was refused. This seed signs people in through the session issuer, whose token service stamps the
/// tenant the person signed in under into the token (<c>tenant_id</c>), and authentication runs before
/// tenant resolution, so a hub connection resolves its tenant from that claim like any other call.
/// Excluding the path would only let a connection with no tenant through.
/// </para>
/// template:end tenancy
/// </summary>
public sealed class NotificationHostSettingsTests
{
    private static readonly string ApiHostDirectory = Path.Combine(
        ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosts", "MMCA.Helpdesk.Web");

    [Fact]
    public void ApiHost_SwitchesPushNotificationsOn_InItsBaseSettings() =>
        ApiHostBaseSettings().GetValue<bool>("PushNotifications:Enabled").Should().BeTrue(
            // template:begin notificationsExampleSwap
            "MapNotificationHub maps the hub, and the requester of a ticket can be told live, only while PushNotifications:Enabled is on");

    // template:end notificationsExampleSwap
    // template:begin tenancy
    [Fact]
    public void ApiHost_KeepsTheHubPath_BehindTheTenantGate()
    {
        var configuration = ApiHostBaseSettings();
        var tenancy = new TenancySettings();
        configuration.GetSection(TenancySettings.SectionName).Bind(tenancy);
        var push = new PushNotificationSettings();
        configuration.GetSection(PushNotificationSettings.SectionName).Bind(push);
        var hubPath = new Microsoft.AspNetCore.Http.PathString(push.HubPath);

        tenancy.Enabled.Should().BeTrue("this seed is the framework's tenancy host");
        tenancy.EffectiveResolutionOrder.Should().Contain(
            TenantResolutionStrategy.Claim,
            "a hub connection carries only its bearer, so its tenant comes from the token's claim");
        tenancy.EffectiveExcludedPathPrefixes
            .Where(prefix => hubPath.StartsWithSegments(prefix, StringComparison.OrdinalIgnoreCase))
            .Should().BeEmpty(
                "the token names its tenant, so the hub resolves one like any other call; excluding {0} would admit a connection with no tenant",
                push.HubPath);
    }

    [Fact]
    public void SignIn_MintsThroughTheSessionIssuer_WhoseTokensNameTheTenant() =>
        typeof(IdentityAuthenticationService).GetConstructors()
            .SelectMany(constructor => constructor.GetParameters())
            .Select(parameter => parameter.ParameterType)
            .Should().Contain(
                typeof(IAuthSessionIssuer),
                "the session issuer's token service stamps the tenant claim the hub's tenant is resolved from; a token minted elsewhere would leave a hub connection with no tenant");

    // template:end tenancy
    private static IConfiguration ApiHostBaseSettings()
    {
        var file = Path.Combine(ApiHostDirectory, "appsettings.json");
        File.Exists(file).Should().BeTrue($"the API host's settings are read from {ApiHostDirectory}");
        return new ConfigurationBuilder().AddJsonFile(file, optional: false, reloadOnChange: false).Build();
    }
}
