using AwesomeAssertions;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using MMCA.Common.UI.Common.Settings;
using MMCA.Helpdesk.UI.Web.Services;
using MMCA.Helpdesk.UI.Web.Tests.Hosting;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Notifications;

/// <summary>
/// The address the live-message hub client connects to is one a WebSocket client accepts. The framework's
/// hub client builds it from <c>Api:ApiEndpoint</c> plus <c>/hubs/notifications</c> and opens its own
/// WebSocket, which refuses every scheme but ws and wss (it maps http and https onto them). Under the
/// local stack this host is configured with the service-discovery name <c>https+http://web</c>, which
/// only an <c>IHttpClientFactory</c> client can resolve, so the host takes the concrete endpoint the
/// orchestrator injects into configuration (<c>services:web:https:0</c>, else <c>services:web:http:0</c>)
/// as its API address everywhere: the typed API client, <c>Api:ApiEndpoint</c> and the sign-in
/// registrations, so the origin the credentials are matched against and the hub address stay one value.
/// With no such endpoint, or an address that is already an absolute http(s) URL, the configured address
/// is used unchanged. Read from the real host, booted in-process; no connection is opened.
/// </summary>
public sealed class HubAddressTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    private const string DiscoveryName = "https+http://web";
    private const string HttpsEndpoint = "https://web.localhost:7443";
    private const string HttpEndpoint = "http://web.localhost:5080";
    private const string AbsoluteAddress = "https://api.localhost:6443";

    // The default PushNotificationSettings.HubPath the framework's hub client appends.
    private const string HubPath = "/hubs/notifications";

    [Fact]
    public async Task DiscoveryName_WithAnHttpsEndpoint_IsReplacedByThatEndpoint()
    {
        var addresses = await BootAsync(new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["Api:BaseAddress"] = DiscoveryName,
            ["services:web:https:0"] = HttpsEndpoint,
            ["services:web:http:0"] = HttpEndpoint,
        });

        addresses.ApiEndpoint.Should().Be(
            HttpsEndpoint,
            "the name lists https first, so the orchestrator's https endpoint is the API address the hub client builds on");
        addresses.ClientOrigin.Should().Be(
            HttpsEndpoint,
            "the typed API client calls the same address, so the origin the credentials are matched against is the hub's");
    }

    [Fact]
    public async Task DiscoveryName_WithOnlyAnHttpEndpoint_IsReplacedByThatEndpoint()
    {
        var addresses = await BootAsync(new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["Api:BaseAddress"] = DiscoveryName,
            ["services:web:http:0"] = HttpEndpoint,
        });

        addresses.ApiEndpoint.Should().Be(HttpEndpoint, "with no https endpoint injected, the http one is the next scheme the name lists");
        addresses.ClientOrigin.Should().Be(HttpEndpoint, "the typed API client calls the same address");
    }

    [Fact]
    public async Task DiscoveryName_WithNoInjectedEndpoint_IsUsedUnchanged()
    {
        var addresses = await BootAsync(new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["Api:BaseAddress"] = DiscoveryName,
        });

        addresses.ApiEndpoint.Should().Be(DiscoveryName, "there is nothing to resolve the name to, so the configured address stands");
        addresses.ClientOrigin.Should().Be(DiscoveryName, "the typed API client keeps the name for the discovery handler to resolve");
    }

    [Fact]
    public async Task AbsoluteAddress_IsUsedUnchanged_EvenWithAnInjectedEndpoint()
    {
        var addresses = await BootAsync(new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["Api:BaseAddress"] = AbsoluteAddress,
            ["services:web:https:0"] = HttpsEndpoint,
        });

        addresses.ApiEndpoint.Should().Be(AbsoluteAddress, "an absolute https address is not a discovery name, so nothing replaces it");
        addresses.ClientOrigin.Should().Be(AbsoluteAddress, "the typed API client calls the configured address");
    }

    [Fact]
    public async Task HubAddress_UnderTheLocalStack_HasASchemeAWebSocketClientAccepts()
    {
        var addresses = await BootAsync(new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["Api:BaseAddress"] = DiscoveryName,
            ["services:web:https:0"] = HttpsEndpoint,
        });

        // Derived as the framework's hub client derives it (NotificationHubService): the same-origin
        // proxy address when one is set, else Api:ApiEndpoint, trimmed, plus the hub path.
        var endpoint = addresses.SameOriginApiEndpoint ?? addresses.ApiEndpoint;
        endpoint.Should().NotBeNull("the hub client throws on a missing endpoint");
        var hubAddress = endpoint!.TrimEnd('/') + HubPath;

        Uri.TryCreate(hubAddress, UriKind.Absolute, out var hubUri).Should().BeTrue($"'{hubAddress}' is the address the hub client connects to");
        hubUri!.Scheme.Should().BeOneOf(
            [Uri.UriSchemeHttps, Uri.UriSchemeHttp],
            $"the hub client hands '{hubAddress}' to a WebSocket client, which maps only http and https onto ws and wss and refuses any other scheme");
    }

    private async Task<HostAddresses> BootAsync(IReadOnlyDictionary<string, string> settings)
    {
        await using var host = factory.WithWebHostBuilder(builder =>
        {
            foreach (var (key, value) in settings)
            {
                builder.UseSetting(key, value);
            }
        });

        var api = host.Services.GetRequiredService<IOptions<ApiSettings>>().Value;

        // The typed client's own configuration, read before any handler runs: the discovery handler
        // rewrites the address only while a call is in flight, so the base address is what the host set.
        using var client = host.Services.GetRequiredService<IHttpClientFactory>().CreateClient(nameof(HelpdeskApiClient));
        client.BaseAddress.Should().NotBeNull("the host gives its typed API client a base address");

        return new HostAddresses(
            api.ApiEndpoint?.TrimEnd('/'),
            api.SameOriginApiEndpoint,
            client.BaseAddress.GetLeftPart(UriPartial.Authority));
    }

    /// <summary>What the booted host resolved: the hub client's inputs and the typed client's origin.</summary>
    /// <param name="ApiEndpoint">The bound <c>Api:ApiEndpoint</c>, without a trailing slash.</param>
    /// <param name="SameOriginApiEndpoint">The bound <c>Api:SameOriginApiEndpoint</c>.</param>
    /// <param name="ClientOrigin">The scheme and authority of the typed API client's base address.</param>
    private sealed record HostAddresses(string? ApiEndpoint, string? SameOriginApiEndpoint, string ClientOrigin);
}
