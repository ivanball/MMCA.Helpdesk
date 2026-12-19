using System.Collections.Concurrent;
using System.Net;
using AwesomeAssertions;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.Testing.Fixtures;
using MMCA.Helpdesk.UI.Web.Services;
using Xunit;
using static MMCA.Helpdesk.UI.Web.Tests.Hosting.HelpdeskUiHostApplicationFactory;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// The organisation comes from the address the visitor used: every API call the UI host makes names,
/// in <c>X-Tenant-Id</c>, the tenant that <c>BrowserHostTenants:Hosts</c> lists for the host name of
/// the visitor's request, matched without regard to case or port. An address the list does not name
/// sends no tenant at all (the API then refuses the call), no other code on the client can name a
/// tenant, the retired <c>Api:TenantId</c> setting changes nothing, and the host refuses to start
/// with no list.
/// </summary>
/// <remarks>
/// Observed on the wire: the real host boots with the two sample addresses the factory supplies, the
/// typed <see cref="HelpdeskApiClient"/> runs with a visitor's request in scope, and its primary
/// handler is swapped for a recorder, so every handler the host composes still runs.
/// </remarks>
public sealed class BrowserHostTenantTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    private const string TenantHeader = "X-Tenant-Id";
    private const string ApiOrigin = "https://api.helpdesk.test:7443";
    private const string PlantedTenant = "initech";

    [Fact]
    public async Task ApiCall_FromTheFirstListedAddress_NamesItsTenant()
    {
        var sent = await CaptureAsync(AcmeHost);

        sent.Should().Equal([AcmeTenant], "the visitor browsed {0}, which the list maps to {1}", AcmeHost, AcmeTenant);
    }

    [Fact]
    public async Task ApiCall_FromTheSecondListedAddress_NamesItsTenant()
    {
        var sent = await CaptureAsync(GlobexHost);

        sent.Should().Equal([GlobexTenant], "the visitor browsed {0}, which the list maps to {1}", GlobexHost, GlobexTenant);
    }

    [Theory]
    [InlineData("LOCALHOST", AcmeTenant)]
    [InlineData("localhost:5173", AcmeTenant)]
    [InlineData("LocalHost:443", AcmeTenant)]
    [InlineData("GLOBEX.LocalHost", GlobexTenant)]
    [InlineData("globex.localhost:7123", GlobexTenant)]
    [InlineData("Globex.Localhost:8443", GlobexTenant)]
    public async Task ApiCall_MatchesTheAddress_IgnoringCaseAndPort(string visitorHost, string expectedTenant)
    {
        var sent = await CaptureAsync(visitorHost);

        sent.Should().Equal([expectedTenant], "the host name {0} differs from a listed one only in case or port", visitorHost);
    }

    [Theory]
    [InlineData("initech.localhost")]
    [InlineData("acme.localhost")]
    [InlineData("localhost.example.com")]
    [InlineData("globex.localhost.example.com")]
    [InlineData("support.example.com:443")]
    public async Task ApiCall_FromAnUnlistedAddress_SendsNoTenantHeader(string visitorHost)
    {
        var sent = await CaptureAsync(visitorHost);

        sent.Should().BeNull(
            "{0} is not on the list, so no tenant may be named for it: no fallback to an entry and no partial match",
            visitorHost);
    }

    [Theory]
    [InlineData(AcmeHost, AcmeTenant)]
    [InlineData(GlobexHost, GlobexTenant)]
    [InlineData("initech.localhost", null)]
    public async Task TenantPlantedOnTheClientDefaults_NeverReachesTheWire(string visitorHost, string? expectedTenant)
    {
        var sent = await CaptureAsync(visitorHost, plantOnDefaultHeaders: true);

        AssertOnlyTheListedTenant(sent, visitorHost, expectedTenant);
    }

    [Theory]
    [InlineData(AcmeHost, AcmeTenant)]
    [InlineData(GlobexHost, GlobexTenant)]
    [InlineData("initech.localhost", null)]
    public async Task TenantPlantedOnTheRequest_NeverReachesTheWire(string visitorHost, string? expectedTenant)
    {
        var sent = await CaptureAsync(visitorHost, plantOnRequest: true);

        AssertOnlyTheListedTenant(sent, visitorHost, expectedTenant);
    }

    [Theory]
    [InlineData("initech.localhost", null)]
    [InlineData(GlobexHost, GlobexTenant)]
    [InlineData(AcmeHost, AcmeTenant)]
    public async Task RetiredTenantSetting_ChangesNothingOnTheWire(string visitorHost, string? expectedTenant)
    {
        var sent = await CaptureAsync(visitorHost, extraSettings: new Dictionary<string, string>(StringComparer.Ordinal)
        {
            ["Api:TenantId"] = PlantedTenant,
        });

        AssertOnlyTheListedTenant(sent, visitorHost, expectedTenant);
    }

    [Fact]
    public async Task Host_RefusesToStart_WithNoAddressList()
    {
        // The base factory boots the same host in Production with no list: appsettings.json holds none
        // and appsettings.Development.json is not read there. The retired setting is given as well, to
        // show it no longer stands in for the list.
        await using var bare = new ProductionHostApplicationFactory<Program>().WithWebHostBuilder(builder =>
        {
            builder.UseSetting("Api:BaseAddress", ApiOrigin);
            builder.UseSetting("Api:TenantId", PlantedTenant);
        });

        var boot = () => bare.Services;

        var failure = boot.Should().Throw<Exception>("the host cannot name any tenant without the list, so it must fail at startup")
            .Which;

        Messages(failure).Should().Contain(
            message => message.Contains("BrowserHostTenants", StringComparison.Ordinal),
            "the failure must be the missing address list, not some other startup error");
    }

    private static IEnumerable<string> Messages(Exception exception)
    {
        yield return exception.Message;
        IEnumerable<Exception> inner = exception switch
        {
            AggregateException aggregate => aggregate.InnerExceptions,
            { InnerException: { } single } => [single],
            _ => [],
        };
        foreach (var message in inner.SelectMany(Messages))
        {
            yield return message;
        }
    }

    private static void AssertOnlyTheListedTenant(string[]? sent, string visitorHost, string? expectedTenant)
    {
        if (expectedTenant is null)
        {
            sent.Should().BeNull("{0} is not on the list, so no tenant header leaves the host, planted or not", visitorHost);
            return;
        }

        sent.Should().Equal(
            [expectedTenant],
            "only the list names the tenant: {0} maps to {1}, and a planted '{2}' never reaches the API",
            visitorHost,
            expectedTenant,
            PlantedTenant);
    }

    /// <summary>
    /// Boots the host, puts a visitor's request for <paramref name="visitorHost"/> in scope, makes one
    /// API call through the host's client pipeline and returns the tenant header values that left it,
    /// or null when none did.
    /// </summary>
    private async Task<string[]?> CaptureAsync(
        string visitorHost,
        bool plantOnDefaultHeaders = false,
        bool plantOnRequest = false,
        IReadOnlyDictionary<string, string>? extraSettings = null)
    {
        var captured = new ConcurrentQueue<string[]?>();

        await using var host = factory.WithWebHostBuilder(builder =>
        {
            builder.UseSetting("Api:BaseAddress", ApiOrigin);
            foreach (var (key, value) in extraSettings ?? new Dictionary<string, string>(StringComparer.Ordinal))
            {
                builder.UseSetting(key, value);
            }

            builder.ConfigureTestServices(services =>
            {
                services.AddHttpContextAccessor();
                services.AddHttpClient<HelpdeskApiClient>(client =>
                    {
                        if (plantOnDefaultHeaders)
                        {
                            client.DefaultRequestHeaders.Add(TenantHeader, PlantedTenant);
                        }
                    })
                    .ConfigurePrimaryHttpMessageHandler(() => new RecordingHandler(captured));
            });
        });

        var accessor = host.Services.GetRequiredService<IHttpContextAccessor>();
        var visitor = new DefaultHttpContext();
        visitor.Connection.RemoteIpAddress = IPAddress.Parse(ApiCallCapture.VisitorAddress);
        visitor.Request.Host = new HostString(visitorHost);
        accessor.HttpContext = visitor;

        try
        {
            await using var scope = host.Services.CreateAsyncScope();
            if (plantOnRequest)
            {
                // The typed client's own pipeline, by its registered name, with the header set on the
                // request itself: what any code holding the client could try.
                var client = scope.ServiceProvider.GetRequiredService<IHttpClientFactory>().CreateClient(nameof(HelpdeskApiClient));
                using var request = new HttpRequestMessage(HttpMethod.Get, "Tickets/1");
                request.Headers.Add(TenantHeader, PlantedTenant);
                using var response = await client.SendAsync(request, TestContext.Current.CancellationToken);
            }
            else
            {
                await scope.ServiceProvider.GetRequiredService<HelpdeskApiClient>()
                    .GetTicketAsync(1, TestContext.Current.CancellationToken);
            }
        }
        finally
        {
            accessor.HttpContext = null;
        }

        captured.Should().ContainSingle("one call was made, so exactly one request left the pipeline");
        return captured.Single();
    }

    /// <summary>Records the tenant header values at send time and answers 404, which nothing retries.</summary>
    private sealed class RecordingHandler(ConcurrentQueue<string[]?> captured) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            captured.Enqueue(request.Headers.TryGetValues(TenantHeader, out var values) ? [.. values] : null);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound) { RequestMessage = request });
        }
    }
}
