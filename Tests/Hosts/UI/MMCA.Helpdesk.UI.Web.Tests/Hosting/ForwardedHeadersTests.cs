using System.Net;
using AwesomeAssertions;
using Microsoft.AspNetCore.Mvc.Testing;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// The UI host adopts the ingress's forwarded headers (ADR-124). Behind an ingress every request
/// arrives from the proxy, so a host that ignores them builds redirects from the container's own name
/// and, worse, hands the rate limiter the proxy's address, putting every visitor in one bucket.
/// </summary>
/// <remarks>
/// Observed through a real redirect rather than through the options object: with an HTTPS port
/// configured, <c>UseHttpsRedirection</c> answers a plain-HTTP request with an absolute URL built from
/// <c>Request.Host</c>, which is the forwarded public host only when the forwarded headers ran first.
/// </remarks>
public sealed class ForwardedHeadersTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    private const string PublicHost = "helpdesk.example.test";

    [Fact]
    public async Task ForwardedHost_FromTheIngress_RewritesRequestHost()
    {
        await using var withHttpsPort = factory.WithWebHostBuilder(builder => builder.UseSetting("https_port", "443"));
        using var client = withHttpsPort.CreateClient(new WebApplicationFactoryClientOptions { AllowAutoRedirect = false });

        using var request = new HttpRequestMessage(HttpMethod.Get, new Uri("/alive", UriKind.Relative));
        request.Headers.Add("X-Forwarded-Proto", "http");
        request.Headers.Add("X-Forwarded-Host", PublicHost);

        using var response = await client.SendAsync(request, TestContext.Current.CancellationToken);

        response.StatusCode.Should().Be(HttpStatusCode.TemporaryRedirect, "a plain-HTTP request is redirected to HTTPS");
        response.Headers.Location.Should().Be(
            new Uri($"https://{PublicHost}/alive"),
            "the redirect must be built from the public host the ingress forwarded, not the container's own name");
    }
}
