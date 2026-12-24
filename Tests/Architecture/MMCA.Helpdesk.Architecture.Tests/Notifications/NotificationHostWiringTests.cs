// template:begin notificationsBrokerSwap
using System.Text.RegularExpressions;
using MMCA.Common.Application.Interfaces.Infrastructure.Notifications;
using MMCA.Common.Infrastructure.Notifications.Push;
using MMCA.Common.Testing.Registrations;
using MMCA.Helpdesk.Architecture.Tests.Messaging;

namespace MMCA.Helpdesk.Architecture.Tests.Notifications;

/// <summary>
/// The API host sends live messages for real and serves the framework's notification hub. Read twice,
/// as the broker wiring is: from the host's real composition run up to the build
/// (<see cref="BrokerHostComposition"/>), where the <see cref="IPushNotificationSender"/> the container
/// template:end notificationsBrokerSwap
/// resolves must be the framework's SignalR sender rather than the null one <c>AddInfrastructure</c>
/// registers; and from <c>Program.cs</c> with its code notes removed, for the order of the calls.
/// <c>AddPushNotifications</c> follows <c>AddInfrastructure</c>, so its sender is the last registration
/// and wins; <c>MapNotificationHub</c> follows <c>UseCommonMiddlewarePipeline</c>, so a hub connection
/// template:begin tenancySwap
/// passes authentication and the tenant gate first, and comes before the host runs.
/// template:end tenancySwap
/// </summary>
public sealed partial class NotificationHostWiringTests
{
    private static readonly string ProgramFile = Path.Combine(
        // template:begin notificationsBrokerSwap
        ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosts", BrokerHostComposition.HostAssemblyName, "Program.cs");

    // template:end notificationsBrokerSwap
    [Fact]
    public void ApiHost_ResolvesTheFrameworksRealSender_NotTheNullOne()
    {
        // template:begin notificationsBrokerSwap
        var (services, failure) = BrokerHostComposition.Compose(new Dictionary<string, string?>(StringComparer.Ordinal));

        // template:end notificationsBrokerSwap
        failure.Should().BeNull("the host composes with its own settings, but it threw: {0}", failure?.Message);
        services.Should().NotBeNull("the composition must reach the host build");

        // template:begin notificationsBrokerSwap
        var sender = BrokerHostComposition.Resolved(services!, typeof(IPushNotificationSender));
        // template:end notificationsBrokerSwap
        sender.Should().NotBeNull("AddInfrastructure registers a sender, so there is always one");
        sender!.ImplementationType.Should().NotBe(
            typeof(NullPushNotificationSender),
            // template:begin notificationsExampleSwap
            "the null sender drops every message, so the requester of a ticket would never be told");
        // template:end notificationsExampleSwap
        sender.ImplementationType.Should().Be(
            typeof(SignalRPushNotificationSender),
            "AddPushNotifications replaces the null sender with the framework's SignalR sender, which reaches the hub");
    }

    /// <summary>
    /// Event handlers are singletons and the framework's sender reads the scope it is resolved in, so a
    /// handler that takes the sender in its constructor keeps one scope for the life of the process, and
    /// the host refuses to start in Development, where the container validates scopes.
    /// </summary>
    [Fact]
    public void ApiHost_HoldsNoScopedService_InASingleton()
    {
        // template:begin notificationsBrokerSwap
        var (services, failure) = BrokerHostComposition.Compose(new Dictionary<string, string?>(StringComparer.Ordinal));

        // template:end notificationsBrokerSwap
        failure.Should().BeNull("the host composes with its own settings, but it threw: {0}", failure?.Message);
        services.Should().NotBeNull("the composition must reach the host build");

        ScopedCaptureCheck.Find(services).Should().BeEmpty(
            "a singleton, an event handler included, takes IServiceScopeFactory and opens a scope per call");
    }

    [Fact]
    public void ApiHost_AddsPushNotifications_AfterTheInfrastructure()
    {
        var code = Code();

        var infrastructure = InfrastructureCall.Match(code);
        var push = PushNotificationsCall.Match(code);
        infrastructure.Success.Should().BeTrue("the host registers the framework infrastructure through AddInfrastructure");
        push.Success.Should().BeTrue("the host registers the hub and the real sender through AddPushNotifications(configuration)");
        push.Index.Should().BeGreaterThan(
            infrastructure.Index,
            "AddInfrastructure registers the null sender, so the real one has to be registered after it to be the one resolved");
    }

    [Fact]
    public void ApiHost_MapsTheHub_AfterTheMiddlewarePipeline_AndBeforeItRuns()
    {
        var code = Code();

        var pipeline = PipelineCall.Match(code);
        var hub = HubCall.Match(code);
        var run = RunCall.Match(code);
        pipeline.Success.Should().BeTrue("the host builds its middleware through UseCommonMiddlewarePipeline");
        hub.Success.Should().BeTrue("the host serves the framework's notification hub through MapNotificationHub()");
        run.Success.Should().BeTrue("the host runs through RunAsync");
        hub.Index.Should().BeGreaterThan(
            pipeline.Index,
            // template:begin tenancySwap
            "the hub is an endpoint: mapped after the pipeline, a connection passes authentication and the tenant gate first");
        // template:end tenancySwap
        hub.Index.Should().BeLessThan(run.Index, "an endpoint mapped after the host runs is never served");
    }

    private static string Code()
    {
        File.Exists(ProgramFile).Should().BeTrue($"the API host's entry point is read from {ProgramFile}");
        var text = File.ReadAllText(ProgramFile);
        return LineNote.Replace(BlockNote.Replace(text, string.Empty), string.Empty);
    }

    [GeneratedRegex(@"\.AddInfrastructure\(", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex InfrastructureCall { get; }

    [GeneratedRegex(@"\.AddPushNotifications\(\s*[\w.]+\s*\)", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex PushNotificationsCall { get; }

    [GeneratedRegex(@"\.UseCommonMiddlewarePipeline\(", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex PipelineCall { get; }

    [GeneratedRegex(@"\.MapNotificationHub\(\s*\)", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex HubCall { get; }

    [GeneratedRegex(@"\.RunAsync\(", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex RunCall { get; }

    [GeneratedRegex(@"/\*.*?\*/", RegexOptions.Singleline, matchTimeoutMilliseconds: 1000)]
    private static partial Regex BlockNote { get; }

    [GeneratedRegex(@"//[^\r\n]*", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex LineNote { get; }
}
