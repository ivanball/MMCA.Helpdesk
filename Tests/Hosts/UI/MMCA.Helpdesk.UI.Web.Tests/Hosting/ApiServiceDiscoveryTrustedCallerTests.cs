using AwesomeAssertions;
using Xunit;
using static MMCA.Helpdesk.UI.Web.Tests.Hosting.ApiCallCapture;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// The trusted-caller secret survives service discovery. Under the AppHost this host names its API
/// "https+http://web", and the service-discovery handler rewrites that to the resolved endpoint
/// mid-pipeline; the trusted-caller gate is the OUTERMOST handler, so it compares the name this host
/// configured, before the rewrite. Were it inside the discovery handler it would see the resolved
/// authority, never match, and silently send no secret, leaving every visitor in one window.
/// </summary>
/// <remarks>
/// A solution scaffolded without an orchestration project calls its API at a fixed address with no
/// discovery name to resolve, so the template drops this file there;
/// <see cref="ApiVisitorForwardingTests"/> covers the secret in every shape.
/// </remarks>
public sealed class ApiServiceDiscoveryTrustedCallerTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    private const string Secret = "test-trusted-caller-secret-0123456789abcdefghijklmnopqrstuvwxyz";
    private const string DiscoveryName = "https+http://web";
    private const string ResolvedEndpoint = "https://api.helpdesk.test:7443";

    [Fact]
    public async Task ApiCall_PresentsTheSecret_AfterDiscoveryRewritesTheAddress()
    {
        var request = await CaptureAsync(
            factory,
            new Dictionary<string, string>(StringComparer.Ordinal)
            {
                ["Api:BaseAddress"] = DiscoveryName,
                ["Services:web:https:0"] = ResolvedEndpoint,
                ["GatewayRateLimiting:TrustedCallerSecret"] = Secret,
            });

        request.SentTo.GetLeftPart(UriPartial.Authority).Should().Be(
            ResolvedEndpoint,
            "service discovery resolved the configured name, so the call went through the discovery handler");
        request.Headers.GetValues(TrustedCallerHeader).Should().Equal(
            [Secret],
            "the gate runs before the rewrite, so it matches the discovery name this host was configured with");
    }
}
