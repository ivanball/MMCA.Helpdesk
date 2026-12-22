using System.Net;
using AwesomeAssertions;
using Microsoft.AspNetCore.Mvc.Testing;
using MMCA.Helpdesk.UI.Web.Tests.Hosting;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.SignIn;

/// <summary>
/// The UI host maps the framework's same-origin API proxy, which is what carries the session to the
/// browser after a sign-in (its session handoff endpoint answers), and a direct browser call to the
/// proxy's path prefix is refused rather than forwarded to the API.
/// </summary>
public sealed class SameOriginProxyTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    private const string ProxyPrefix = "/api";
    private const string CookieHandoffPath = "/auth/session-cookie/handoff";

    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    [Fact]
    public async Task SessionHandoffEndpoint_IsMapped()
    {
        using var browser = Browser();
        using var content = new StringContent("{}", System.Text.Encoding.UTF8, "application/json");

        using var response = await browser.PostAsync(new Uri(CookieHandoffPath, UriKind.Relative), content, Cancel);

        response.StatusCode.Should().NotBe(HttpStatusCode.NotFound,
            "the sign-in hands the session to the browser through the framework's handoff endpoint, which comes with the same-origin proxy");
        response.StatusCode.Should().NotBe(HttpStatusCode.MethodNotAllowed);
    }

    [Theory]
    [InlineData("GET", "/Auth/my-sessions")]
    [InlineData("POST", "/Auth/login")]
    public async Task DirectCall_ToTheProxyPrefix_IsRefused(string method, string apiPath)
    {
        using var browser = Browser();
        using var request = new HttpRequestMessage(new HttpMethod(method), new Uri(ProxyPrefix + apiPath, UriKind.Relative));
        if (method == "POST")
        {
            request.Content = new StringContent("{}", System.Text.Encoding.UTF8, "application/json");
        }

        using var response = await browser.SendAsync(request, Cancel);

        response.StatusCode.Should().BeOneOf(
            [HttpStatusCode.NotFound, HttpStatusCode.Forbidden],
            "a browser reaches the API only through the host's own components, never by calling the proxy prefix itself (a 502 or 504 here means the host tried to forward it)");
    }

    private HttpClient Browser() =>
        factory.CreateClient(new WebApplicationFactoryClientOptions
        {
            AllowAutoRedirect = false,
            // template:begin tenancySwap
            BaseAddress = new Uri("https://" + HelpdeskUiHostApplicationFactory.AcmeHost),
            // template:end tenancySwap
        });
}
