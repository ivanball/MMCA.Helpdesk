using System.Text.RegularExpressions;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.AspNetCore.Routing;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.API.Startup;
using MMCA.Common.Infrastructure;
using MMCA.Common.Infrastructure.Notifications.Push;

namespace MMCA.Helpdesk.Architecture.Tests.Notifications;

/// <summary>
/// The hub requires a signed-in caller. <see cref="AnonymousEndpointTests"/> does not cover it: it scans
/// this app's own API assemblies, and the hub is the framework's (<c>NotificationHub</c> in
/// MMCA.Common.Infrastructure). So the hub is mapped here the way the API host maps it, by the
/// framework's <c>MapNotificationHub()</c> over the host's own base settings, in a bare application that
/// is built and never started (no port, no connection), and every endpoint under the hub path must
/// carry authorization metadata and none that allows anonymous callers. <c>Program.cs</c> may map the
/// hub only through that call: a hand-made <c>MapHub</c> could be opened with <c>AllowAnonymous</c>.
/// </summary>
public sealed partial class NotificationHubAuthorizationTests
{
    private static readonly string ApiHostDirectory = Path.Combine(
        ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosts", "MMCA.Helpdesk.Web");

    [Fact]
    public async Task TheHubTheApiHostServes_RefusesAnonymousCallers()
    {
        var file = Path.Combine(ApiHostDirectory, "appsettings.json");
        File.Exists(file).Should().BeTrue($"the API host's settings are read from {ApiHostDirectory}");

        var builder = WebApplication.CreateEmptyBuilder(new WebApplicationOptions { EnvironmentName = "Production" });
        builder.Configuration.AddJsonFile(file, optional: false, reloadOnChange: false);
        builder.Services.AddLogging();
        builder.Services.AddRouting();
        builder.Services.AddAuthorization();
        builder.Services.AddPushNotifications(builder.Configuration);
        builder.Services.AddSingleton<IServer, NoServer>();
        await using var app = builder.Build();

        app.MapNotificationHub();

        var hubPath = app.Services.GetRequiredService<Microsoft.Extensions.Options.IOptions<PushNotificationSettings>>().Value.HubPath;
        var endpoints = ((IEndpointRouteBuilder)app).DataSources
            .SelectMany(source => source.Endpoints)
            .OfType<RouteEndpoint>()
            .Where(endpoint => endpoint.RoutePattern.RawText?.StartsWith(hubPath, StringComparison.OrdinalIgnoreCase) == true)
            .ToList();

        endpoints.Should().NotBeEmpty(
            "with the API host's settings MapNotificationHub maps the hub at {0} (PushNotifications:Enabled)",
            hubPath);
        endpoints.Should().OnlyContain(
            endpoint => endpoint.Metadata.GetOrderedMetadata<IAuthorizeData>().Count > 0,
            "every endpoint of the hub, the negotiation included, requires a signed-in caller");
        endpoints.Should().OnlyContain(
            endpoint => endpoint.Metadata.GetMetadata<IAllowAnonymous>() == null,
            "no endpoint of the hub admits an anonymous caller");
    }

    [Fact]
    public void ApiHost_MapsTheHub_OnlyThroughTheFrameworkCall()
    {
        var programFile = Path.Combine(ApiHostDirectory, "Program.cs");
        File.Exists(programFile).Should().BeTrue($"the API host's entry point is read from {programFile}");
        var text = File.ReadAllText(programFile);
        var code = LineNote.Replace(BlockNote.Replace(text, string.Empty), string.Empty);

        HandMadeHub.IsMatch(code).Should().BeFalse(
            "the framework's MapNotificationHub() keeps the hub's [Authorize]; a hand-made MapHub can be opened to anonymous callers");
    }

    /// <summary>A server that never listens: the application is built to read its endpoints, never started.</summary>
    private sealed class NoServer : IServer
    {
        public IFeatureCollection Features { get; } = new FeatureCollection();

        public Task StartAsync<TContext>(IHttpApplication<TContext> application, CancellationToken cancellationToken)
            where TContext : notnull =>
            throw new InvalidOperationException("This application is built to read its endpoints and is never started.");

        public Task StopAsync(CancellationToken cancellationToken) => Task.CompletedTask;

        public void Dispose()
        {
        }
    }

    [GeneratedRegex(@"\.MapHub\s*<", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex HandMadeHub { get; }

    [GeneratedRegex(@"/\*.*?\*/", RegexOptions.Singleline, matchTimeoutMilliseconds: 1000)]
    private static partial Regex BlockNote { get; }

    [GeneratedRegex(@"//[^\r\n]*", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex LineNote { get; }
}
