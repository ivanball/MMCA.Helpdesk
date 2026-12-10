using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using AwesomeAssertions;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Helpdesk.UI.Web.Services;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// Boots the real UI host with extra settings, resolves the typed <see cref="HelpdeskApiClient"/> with
/// a visitor's request in scope, and records the one call it makes instead of sending it: the primary
/// handler is swapped for a recorder, so every handler the host composes still runs.
/// </summary>
internal static class ApiCallCapture
{
    internal const string TrustedCallerHeader = "X-Internal-Caller-Key";
    internal const string VisitorAddress = "203.0.113.7";
    internal const string VisitorUserAgent = "Mozilla/5.0 (Helpdesk visitor test)";

    /// <summary>Runs one API call through the host's client pipeline and returns what left it.</summary>
    /// <param name="factory">The booted UI host.</param>
    /// <param name="settings">Host settings applied before the host's own composition reads them.</param>
    /// <returns>The recorded request.</returns>
    internal static async Task<SentRequest> CaptureAsync(
        WebApplicationFactory<Program> factory,
        IReadOnlyDictionary<string, string> settings)
    {
        var captured = new ConcurrentQueue<SentRequest>();

        await using var host = factory.WithWebHostBuilder(builder =>
        {
            foreach (var (key, value) in settings)
            {
                builder.UseSetting(key, value);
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
    /// The address is copied at send time: a service-discovery handler restores the unresolved
    /// address on the request once the call returns.
    /// </remarks>
    /// <param name="Message">The outbound request.</param>
    /// <param name="SentTo">The address the request was sent to.</param>
    internal sealed record SentRequest(HttpRequestMessage Message, Uri SentTo)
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
