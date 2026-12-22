using System.Collections.Concurrent;
using System.Net;
using System.Security.Cryptography;
using AwesomeAssertions;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.UI.Services.Auth.Tokens;
using MMCA.Helpdesk.UI.Web.Services;
using Moq;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// The UI host's ticket calls carry the signed-in person: the typed <see cref="HelpdeskApiClient"/>
/// sends the access token the session holds as a bearer token, and sends none for a visitor.
/// </summary>
/// <remarks>
/// Observed on the wire: the real host boots, the session's token store is replaced by a double that
/// holds a token generated for the test, and the client's primary handler is swapped for a recorder,
/// so every handler the host composes still runs.
/// </remarks>
public sealed class TicketsApiBearerTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    [Fact]
    public async Task ApiCall_OfASignedInPerson_SendsTheirAccessTokenAsBearer()
    {
        var accessToken = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32));

        var sent = await CaptureAsync(accessToken);

        sent.Headers.Authorization.Should().NotBeNull("the API requires a signed-in caller, so the call names one");
        sent.Headers.Authorization!.Scheme.Should().Be("Bearer");
        sent.Headers.Authorization.Parameter.Should().Be(accessToken);
    }

    [Fact]
    public async Task ApiCall_OfAVisitor_SendsNoBearer()
    {
        var sent = await CaptureAsync(accessToken: null);

        sent.Headers.Authorization.Should().BeNull("a visitor has no token to send");
    }

    private async Task<HttpRequestMessage> CaptureAsync(string? accessToken)
    {
        var captured = new ConcurrentQueue<HttpRequestMessage>();
        var tokens = new Mock<ITokenStorageService>();
        tokens.Setup(t => t.GetAccessTokenAsync()).ReturnsAsync(accessToken);

        await using var host = factory.WithWebHostBuilder(builder => builder.ConfigureTestServices(services =>
        {
            // Last registration wins, whichever lifetime the host gave the session's token store.
            services.AddScoped(_ => tokens.Object);
            services.AddHttpClient<HelpdeskApiClient>()
                .ConfigurePrimaryHttpMessageHandler(() => new RecordingHandler(captured));
        }));

        await using var scope = host.Services.CreateAsyncScope();
        await scope.ServiceProvider.GetRequiredService<HelpdeskApiClient>().GetTicketAsync(1, Cancel);

        captured.Should().ContainSingle("the client makes exactly one call for one ticket");
        return captured.Single();
    }

    /// <summary>Records the outbound request and answers 404, which no resilience policy retries.</summary>
    private sealed class RecordingHandler(ConcurrentQueue<HttpRequestMessage> captured) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            captured.Enqueue(request);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound) { RequestMessage = request });
        }
    }
}
