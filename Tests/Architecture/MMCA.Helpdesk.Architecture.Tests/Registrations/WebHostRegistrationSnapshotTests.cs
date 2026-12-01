using System.Diagnostics;
using System.Globalization;
using System.Runtime.CompilerServices;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using MMCA.Common.Application.Interfaces.Navigation;
using MMCA.Common.Application.Services.Navigation;
using MMCA.Common.Testing.Registrations;
using MMCA.Helpdesk.Tickets.Domain.Tickets;

namespace MMCA.Helpdesk.Architecture.Tests.Registrations;

/// <summary>
/// Golden registration graph of the API host (<c>MMCA.Helpdesk.Web</c>), captured with
/// <see cref="RegistrationGraphSnapshot"/> over the host's REAL composition: its own
/// <c>Program.cs</c> runs up to <c>builder.Build()</c>, the collection is captured there, and the
/// build is abandoned, so no database, port or broker is touched. A framework upgrade that changes any
/// registration, lifetime, scan result or decorator position therefore shows up as a reviewable diff
/// of the golden file instead of a runtime surprise. Regenerate deliberately with
/// <c>MMCA_UPDATE_REGISTRATION_SNAPSHOTS=1</c>, then review the diff.
/// </summary>
/// <remarks>
/// The golden describes this seed's exact shape, so the template excludes this folder: a scaffolded
/// app with a different engine or shape would never match it.
/// </remarks>
public sealed class WebHostRegistrationSnapshotTests
{
    private const string UpdateVariable = "MMCA_UPDATE_REGISTRATION_SNAPSHOTS";
    private const string HostAssemblyName = "MMCA.Helpdesk.Web";
    private const string CapturedMessage = "Registration graph captured; the host build is abandoned on purpose.";
    private const string NotCapturedMessage = "The host was built without a registration capture; it is stopped before it runs.";

    private static readonly string HostDirectory = Path.Combine(
        ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosts", HostAssemblyName);

    [Fact]
    public void WebHost_MatchesTheGoldenRegistrationGraph()
    {
        var actual = CaptureHostRegistrations().Text;

        actual.Should().Contain("MMCA.Helpdesk.Tickets", "the capture must come from the composed host, after module registration");
        AssertGolden(actual, "Web");
    }

    /// <summary>
    /// Runs the framework's navigation start-up check over the host's REAL composition. The module
    /// registers no populator of its own, so this proves the host still starts on the framework's
    /// open-generic default: every navigation the host maps is includable, and the populator for the
    /// aggregate resolves.
    /// </summary>
    /// <returns>A task that completes when the check has run.</returns>
    [Fact]
    public async Task WebHost_NavigationPopulatorStartupCheck_Passes()
    {
        var services = CaptureHostRegistrations().Services;
        var validatorType = services
            .Where(descriptor => descriptor.ServiceType == typeof(IHostedService))
            .Select(descriptor => descriptor.ImplementationType)
            .Single(type => string.Equals(type?.Name, "NavigationPopulatorStartupValidator", StringComparison.Ordinal))!;

        await using var provider = services.BuildServiceProvider();
        var validator = (IHostedService)ActivatorUtilities.CreateInstance(provider, validatorType);

        // Throws InvalidOperationException naming every navigation no populator covers.
        await validator.StartAsync(TestContext.Current.CancellationToken);

        await using var scope = provider.CreateAsyncScope();
        scope.ServiceProvider.GetRequiredService<INavigationPopulator<Ticket>>()
            .Should().BeOfType<NullNavigationPopulator<Ticket>>();
    }

    /// <summary>
    /// Runs the host's entry point and captures its service collection when the host starts building.
    /// </summary>
    /// <remarks>
    /// The generic host announces <c>HostBuilding</c> on the <c>Microsoft.Extensions.Hosting</c>
    /// diagnostic listener with the finished builder, the same hook <c>WebApplicationFactory</c> uses.
    /// The observer captures the collection and throws, which unwinds the entry point out of
    /// <c>Build()</c> before anything runs. The arguments pin the environment, the content root (the
    /// host's own folder, so its appsettings apply) and the application name (otherwise the test
    /// assembly, being the process entry assembly, would be scanned for MVC application parts).
    /// </remarks>
    private static (string Text, IServiceCollection Services) CaptureHostRegistrations()
    {
        var entryPoint = Assembly.Load(new AssemblyName(HostAssemblyName)).EntryPoint
            ?? throw new InvalidOperationException($"{HostAssemblyName} has no entry point.");

        using var capture = new HostBuildingCapture();
        using var subscription = DiagnosticListener.AllListeners.Subscribe(capture);

        string[] args =
        [
            "--environment=Production",
            $"--contentRoot={HostDirectory}",
            $"--applicationName={HostAssemblyName}",
        ];

        try
        {
            capture.Armed = true;
            entryPoint.Invoke(null, entryPoint.GetParameters().Length == 0 ? null : [args]);
        }
        catch (TargetInvocationException ex) when (ex.InnerException is OperationCanceledException cancelled
            && (string.Equals(cancelled.Message, CapturedMessage, StringComparison.Ordinal)
                || string.Equals(cancelled.Message, NotCapturedMessage, StringComparison.Ordinal)))
        {
            // Expected: the observer abandons the build, captured or not; a missing capture fails below.
        }
        finally
        {
            capture.Armed = false;
        }

        return capture.Text is { } text && capture.Services is { } captured
            ? (text, captured)
            : throw new InvalidOperationException(
                $"{HostAssemblyName} returned without building a host, so no registration graph was captured.");
    }

    private static void AssertGolden(string actual, string name, [CallerFilePath] string callerPath = "")
    {
        // One golden per runtime: the ASP.NET Core shared framework registers different internals on
        // each major version.
        var fileName = string.Create(CultureInfo.InvariantCulture, $"{name}.net{Environment.Version.Major}.registrations.txt");
        var goldenPath = Path.Combine(Path.GetDirectoryName(callerPath)!, fileName);

        if (string.Equals(Environment.GetEnvironmentVariable(UpdateVariable), "1", StringComparison.Ordinal))
        {
            File.WriteAllText(goldenPath, actual);
            return;
        }

        File.Exists(goldenPath).Should().BeTrue(
            $"the golden file {fileName} must exist; generate it with {UpdateVariable}=1 and review it");

        var expected = File.ReadAllText(goldenPath).ReplaceLineEndings("\n");
        actual.Should().Be(expected,
            "the API host's registration graph changed; if the change is intended, regenerate the golden "
            + $"file with {UpdateVariable}=1 and review the diff");
    }

    /// <summary>Subscribes to the hosting diagnostic listener and captures the first building host.</summary>
    private sealed class HostBuildingCapture : IObserver<DiagnosticListener>, IObserver<KeyValuePair<string, object?>>, IDisposable
    {
        private readonly List<IDisposable> _subscriptions = [];

        // Flows with the entry point's own execution only, so a host another test builds in parallel on
        // another thread is never captured.
        private readonly AsyncLocal<bool> _armed = new();

        public bool Armed { get => _armed.Value; set => _armed.Value = value; }

        public string? Text { get; private set; }

        public IServiceCollection? Services { get; private set; }

        public void OnNext(DiagnosticListener value)
        {
            if (string.Equals(value.Name, "Microsoft.Extensions.Hosting", StringComparison.Ordinal))
            {
                lock (_subscriptions)
                {
                    _subscriptions.Add(value.Subscribe(this));
                }
            }
        }

        public void OnNext(KeyValuePair<string, object?> value)
        {
            if (!Armed)
            {
                return;
            }

            if (string.Equals(value.Key, "HostBuilt", StringComparison.Ordinal))
            {
                // Never let the host run: reaching here means the capture below did not fire, and the
                // entry point would otherwise go on to migrate a database and serve.
                throw new OperationCanceledException(NotCapturedMessage);
            }

            if (!string.Equals(value.Key, "HostBuilding", StringComparison.Ordinal))
            {
                return;
            }

            // WebApplicationBuilder announces its host through an IHostBuilder adapter, whose
            // ConfigureServices callbacks run right after this event with the finished collection.
            switch (value.Value)
            {
                case IHostApplicationBuilder builder:
                    Capture(builder.Services);
                    break;
                case IHostBuilder hostBuilder:
                    hostBuilder.ConfigureServices((_, services) => Capture(services));
                    break;
                default:
                    break;
            }
        }

        private void Capture(IServiceCollection services)
        {
            // Only the lines naming an MMCA type: the ASP.NET Core host's own logging, options and
            // metrics registrations differ in order between Windows and the Linux CI runner.
            Text = string.Concat(RegistrationGraphSnapshot.Capture(services)
                // Sorted: a module scan registers in compiled type order, which follows source-file
                // order and differs between Windows and the Linux CI runner. The golden pins each
                // registration's lifetime and decorator chain, not the order between service types.
                .Where(line => line.Contains("MMCA.", StringComparison.Ordinal))
                .Order(StringComparer.Ordinal)
                .Select(line => line + "\n"));

            // A copy: the host's own collection is made read-only once Build() goes on.
            IServiceCollection copy = new ServiceCollection();
            foreach (var descriptor in services)
            {
                copy.Add(descriptor);
            }

            Services = copy;

            // Abandons the build: the entry point unwinds out of Build() before anything runs.
            throw new OperationCanceledException(CapturedMessage);
        }

        public void OnCompleted()
        {
        }

        public void OnError(Exception error)
        {
        }

        public void Dispose()
        {
            lock (_subscriptions)
            {
                foreach (var subscription in _subscriptions)
                {
                    subscription.Dispose();
                }

                _subscriptions.Clear();
            }
        }
    }
}
