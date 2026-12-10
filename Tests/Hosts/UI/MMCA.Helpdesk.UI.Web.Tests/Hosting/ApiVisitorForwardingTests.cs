using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using AwesomeAssertions;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Helpdesk.UI.Web.Services;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// The UI host's calls to the API carry the visitor behind the render and, when a trusted-caller
/// secret is configured, the secret that makes the API believe it. The API meters anonymous requests
/// per client address, and every call this host makes leaves from its own address, so without both
/// every visitor the host serves shares one anonymous window at the API.
/// </summary>
/// <remarks>
/// Observed on the wire: the real host is booted, the typed <see cref="HelpdeskApiClient"/> is
/// resolved from it with a request in scope, and its primary handler is swapped for one that records
/// the outbound request instead of sending it. The API address stays the service-discovery name the
/// host ships with ("https+http://web"), resolved here to a fixed test endpoint, so the trusted-caller
/// gate is shown to match the address this host configured rather than the one discovery resolves.
/// </remarks>
public sealed class ApiVisitorForwardingTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    private const string Secret = "test-trusted-caller-secret-0123456789abcdefghijklmnopqrstuvwxyz";
    private const string TrustedCallerHeader = "X-Internal-Caller-Key";
    private const string VisitorAddress = "203.0.113.7";
    private const string VisitorUserAgent = "Mozilla/5.0 (Helpdesk visitor test)";
    private const string ResolvedApiEndpoint = "https://api.helpdesk.test:7443";

    [Fact]
    public async Task ApiCall_ForwardsTheVisitorAddressAndUserAgent()
    {
        var request = await CaptureApiCallAsync(secret: null);

        request.Headers.GetValues("X-Forwarded-For").Should().Equal(
            [VisitorAddress],
            "the API can only count a visitor it is told about; this host's own address is every visitor's");
        request.Headers.UserAgent.ToString().Should().Be(VisitorUserAgent);
    }

    [Fact]
    public async Task ApiCall_PresentsTheTrustedCallerSecret_WhenOneIsConfigured()
    {
        var request = await CaptureApiCallAsync(Secret);

        request.SentTo.GetLeftPart(UriPartial.Authority).Should().Be(
            ResolvedApiEndpoint,
            "service discovery resolved the configured name, so the call really went through the host's pipeline");
        request.Headers.GetValues(TrustedCallerHeader).Should().Equal(
            [Secret],
            "without the secret the API never reads the forwarded visitor, so every visitor shares one window");
    }

    [Fact]
    public async Task ApiCall_PresentsNoTrustedCallerHeader_WithoutASecret()
    {
        var request = await CaptureApiCallAsync(secret: null);

        request.Headers.Contains(TrustedCallerHeader).Should().BeFalse(
            "the exemption is opt in: with no secret configured the host registers nothing");
    }

    private async Task<SentRequest> CaptureApiCallAsync(string? secret)
    {
        var captured = new ConcurrentQueue<SentRequest>();

        await using var host = factory.WithWebHostBuilder(builder =>
        {
            builder.UseSetting("Services:web:https:0", ResolvedApiEndpoint);
            if (secret is not null)
            {
                builder.UseSetting("GatewayRateLimiting:TrustedCallerSecret", secret);
            }

            builder.ConfigureTestServices(services =>
            {
                // Registered here as well, so the test can put a request in scope whatever the host wires.
                services.AddHttpContextAccessor();
                services.AddHttpClient<HelpdeskApiClient>()
                    .ConfigurePrimaryHttpMessageHandler(() => new RecordingHandler(captured));
            });
        });

        var accessor = host.Services.GetRequiredService<IHttpContextAccessor>();
        var visitor = new DefaultHttpContext();
        visitor.Connection.RemoteIpAddress = IPAddress.Parse(VisitorAddress);
        visitor.Request.Headers.UserAgent = VisitorUserAgent;
        accessor.HttpContext = visitor;

        try
        {
            await using var scope = host.Services.CreateAsyncScope();
            await scope.ServiceProvider.GetRequiredService<HelpdeskApiClient>()
                .GetTicketAsync(1, TestContext.Current.CancellationToken);
        }
        finally
        {
            accessor.HttpContext = null;
        }

        captured.Should().ContainSingle("the client makes exactly one call for one ticket");
        return captured.Single();
    }

    /// <summary>The request as it left the pipeline, and the address it was sent to.</summary>
    /// <remarks>
    /// The address is copied at send time: the service-discovery handler restores the unresolved
    /// address on the request once the call returns.
    /// </remarks>
    private sealed record SentRequest(HttpRequestMessage Message, Uri SentTo)
    {
        public HttpRequestHeaders Headers => Message.Headers;
    }

    /// <summary>Records the outbound request and answers 404, which no resilience policy retries.</summary>
    private sealed class RecordingHandler(ConcurrentQueue<SentRequest> captured) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            captured.Enqueue(new SentRequest(request, request.RequestUri!));
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound) { RequestMessage = request });
        }
    }
}
