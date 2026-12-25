// template:begin spanish
using System.Globalization;
// template:end spanish
using AwesomeAssertions;
using Xunit;
using static MMCA.Helpdesk.UI.Web.Tests.Hosting.ApiCallCapture;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// The UI host's calls to the API carry the visitor behind the render and, when a trusted-caller
/// secret is configured, the secret that makes the API believe it. The API meters anonymous requests
/// per client address, and every call this host makes leaves from its own address, so without both
/// every visitor the host serves shares one anonymous window at the API.
/// </summary>
/// <remarks>
/// Observed on the wire (<see cref="ApiCallCapture"/>). The API address is pinned to a concrete test
/// origin, so the facts hold whether or not the host resolves its API through service discovery; the
/// discovery case has its own facts in <c>ApiServiceDiscoveryTrustedCallerTests</c> (an orchestrated solution only).
/// </remarks>
public sealed class ApiVisitorForwardingTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    private const string Secret = "test-trusted-caller-secret-0123456789abcdefghijklmnopqrstuvwxyz";
    private const string ApiOrigin = "https://api.helpdesk.test:7443";

    [Fact]
    public async Task ApiCall_ForwardsTheVisitorAddressAndUserAgent()
    {
        var request = await CaptureAsync(factory, Settings(secret: null));

        request.Headers.GetValues("X-Forwarded-For").Should().Equal(
            [VisitorAddress],
            "the API can only count a visitor it is told about; this host's own address is every visitor's");
        request.Headers.UserAgent.ToString().Should().Be(VisitorUserAgent);
    }

    // template:begin spanish
    [Fact]
    public async Task ApiCall_NamesTheLanguageOfThePage()
    {
        var before = CultureInfo.CurrentUICulture;
        CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo("es");
        try
        {
            var request = await CaptureAsync(factory, Settings(secret: null));

            request.Headers.AcceptLanguage.ToString().Should().Be(
                "es",
                "the API translates its error texts by this header, and a Spanish page would show them in English without it");
        }
        finally
        {
            CultureInfo.CurrentUICulture = before;
        }
    }

    // template:end spanish
    [Fact]
    public async Task ApiCall_PresentsTheTrustedCallerSecret_WhenOneIsConfigured()
    {
        var request = await CaptureAsync(factory, Settings(Secret));

        request.SentTo.GetLeftPart(UriPartial.Authority).Should().Be(
            ApiOrigin,
            "the call goes to the API address this host is configured with");
        request.Headers.GetValues(TrustedCallerHeader).Should().Equal(
            [Secret],
            "without the secret the API never reads the forwarded visitor, so every visitor shares one window");
    }

    [Fact]
    public async Task ApiCall_PresentsNoTrustedCallerHeader_WithoutASecret()
    {
        var request = await CaptureAsync(factory, Settings(secret: null));

        request.Headers.Contains(TrustedCallerHeader).Should().BeFalse(
            "the exemption is opt in: with no secret configured the host registers nothing");
    }

    private static Dictionary<string, string> Settings(string? secret)
    {
        var settings = new Dictionary<string, string>(StringComparer.Ordinal) { ["Api:BaseAddress"] = ApiOrigin };
        if (secret is not null)
        {
            settings["GatewayRateLimiting:TrustedCallerSecret"] = secret;
        }

        return settings;
    }
}
