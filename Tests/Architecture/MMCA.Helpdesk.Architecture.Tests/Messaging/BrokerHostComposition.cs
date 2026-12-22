using System.Diagnostics;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using MMCA.Common.Application.Interfaces.Events;
using MMCA.Common.Azure;
using MMCA.Common.Infrastructure;
using MMCA.Common.Infrastructure.Messaging.Broker;

namespace MMCA.Helpdesk.Architecture.Tests.Messaging;

/// <summary>
/// What the broker tests share: the API host's composition run up to <c>builder.Build()</c> with
/// extra settings on its command line (the build is abandoned, so no database, port or broker is
/// touched), the host's consumer declarations (<c>Hosting/BrokerConsumers.Register</c>, bound by name
/// so a missing declaration fails one test rather than the whole project's build), the integration
/// events the modules handle, and the broker topology a declaration produces.
/// </summary>
/// <remarks>
/// The capture is the hook <c>WebHostRegistrationSnapshotTests</c> uses: the generic host announces
/// <c>HostBuilding</c> on the <c>Microsoft.Extensions.Hosting</c> diagnostic listener. That test's
/// folder does not ship in a scaffold, so the hook is repeated here.
/// </remarks>
internal static class BrokerHostComposition
{
    /// <summary>The API host's assembly, renamed with the app.</summary>
    public const string HostAssemblyName = "MMCA.Helpdesk.Web";

    /// <summary>The provider name the Azure Service Bus adapter registers its transport under.</summary>
    public const string ServiceBusProvider = "AzureServiceBus";

    /// <summary>The settings that select the Service Bus transport, none of them a secret.</summary>
    public static readonly IReadOnlyDictionary<string, string?> ServiceBusSettings = new Dictionary<string, string?>(StringComparer.Ordinal)
    {
        ["MessageBus:Provider"] = ServiceBusProvider,
        ["MessageBus:AzureServiceBus:FullyQualifiedNamespace"] = "architecture-tests.servicebus.windows.net",
        ["Application:Namespace"] = "architecture-tests",
    };

    private const string DeclarationsTypeName = HostAssemblyName + ".Hosting.BrokerConsumers";
    private const string CapturedMessage = "Broker composition captured; the host build is abandoned on purpose.";
    private const string NotCapturedMessage = "The host was built without a broker composition capture; it is stopped before it runs.";

    private static readonly string HostDirectory = Path.Combine(
        ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosts", HostAssemblyName);

    /// <summary>
    /// The host's consumer declarations: the static <c>Register(IBrokerConsumerBuilder)</c> of
    /// <c>BrokerConsumers</c> in the API host's <c>Hosting</c> folder.
    /// </summary>
    /// <returns>The declarations, as the callback <c>AddBrokerMessaging</c> takes.</returns>
    public static Action<IBrokerConsumerBuilder> Declarations()
    {
        var type = Assembly.Load(new AssemblyName(HostAssemblyName)).GetType(DeclarationsTypeName, throwOnError: false);
        type.Should().NotBeNull(
            "the API host declares the integration events it consumes in {0}.Register(IBrokerConsumerBuilder consumers), which it hands to AddBrokerMessaging",
            DeclarationsTypeName);

        var register = type.GetMethod(
            "Register",
            BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static,
            [typeof(IBrokerConsumerBuilder)]);
        register.Should().NotBeNull("{0} declares a static Register(IBrokerConsumerBuilder consumers)", DeclarationsTypeName);
        register.ReturnType.Should().Be(typeof(void), "AddBrokerMessaging takes an Action<IBrokerConsumerBuilder>");

        return register.CreateDelegate<Action<IBrokerConsumerBuilder>>();
    }

    /// <summary>
    /// Every integration event a module handles: the event type of each closed
    /// <see cref="IIntegrationEventHandler{TEvent}"/> in the module application assemblies of the map.
    /// </summary>
    /// <returns>The handled event types, distinct and ordered by name.</returns>
    public static IReadOnlyList<Type> HandledEvents() =>
        new HelpdeskArchitectureMap().ModuleApplication()
            .SelectMany(assembly => assembly.GetTypes())
            .Where(type => type is { IsClass: true, IsAbstract: false, IsGenericTypeDefinition: false })
            .SelectMany(type => type.GetInterfaces())
            .Where(contract => contract.IsGenericType && contract.GetGenericTypeDefinition() == typeof(IIntegrationEventHandler<>))
            .Select(contract => contract.GetGenericArguments()[0])
            .Distinct()
            .OrderBy(type => type.FullName, StringComparer.Ordinal)
            .ToList();

    /// <summary>
    /// The topology a real <c>AddBrokerMessaging</c> call builds from the given declarations, over
    /// the Service Bus transport and in-memory settings. Registration only: nothing connects.
    /// </summary>
    /// <param name="declarations">The consumer declarations.</param>
    /// <returns>The registered topology.</returns>
    public static BrokerTopology TopologyOf(Action<IBrokerConsumerBuilder> declarations)
    {
        var services = new ServiceCollection();
        services.AddLogging();
        services.AddAzureServiceBusTransport();
        var settings = new Dictionary<string, string?>(ServiceBusSettings, StringComparer.Ordinal)
        {
            // The host's own name, which a running host always has; the queue is named after it.
            ["applicationName"] = HostAssemblyName,
        };
        services.AddBrokerMessaging(new ConfigurationBuilder().AddInMemoryCollection(settings).Build(), declarations);

        return services
            .Where(descriptor => descriptor.ServiceType == typeof(BrokerTopology))
            .Select(descriptor => descriptor.ImplementationInstance)
            .OfType<BrokerTopology>()
            .Single();
    }

    /// <summary>
    /// Runs the API host's entry point with the given settings added to its command line and captures
    /// its service collection when the host starts building.
    /// </summary>
    /// <param name="settings">Configuration keys and values, as the host would read them.</param>
    /// <returns>The composed collection, or the exception the composition threw before it.</returns>
    public static (IServiceCollection? Services, Exception? Failure) Compose(IReadOnlyDictionary<string, string?> settings)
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
            .. settings.Select(setting => $"--{setting.Key}={setting.Value}"),
        ];

        Exception? failure = null;
        try
        {
            capture.Armed = true;
            entryPoint.Invoke(null, entryPoint.GetParameters().Length == 0 ? null : [args]);
        }
        catch (TargetInvocationException ex) when (ex.InnerException is OperationCanceledException cancelled
            && (string.Equals(cancelled.Message, CapturedMessage, StringComparison.Ordinal)
                || string.Equals(cancelled.Message, NotCapturedMessage, StringComparison.Ordinal)))
        {
            // Expected: the observer abandons the build, captured or not.
        }
        catch (TargetInvocationException ex)
        {
            failure = ex.InnerException ?? ex;
        }
        finally
        {
            capture.Armed = false;
        }

        return (capture.Services, failure);
    }

    /// <summary>The last registration of a service type, or null when there is none.</summary>
    /// <param name="services">The composed collection.</param>
    /// <param name="serviceType">The service type.</param>
    /// <returns>The descriptor the container resolves.</returns>
    public static ServiceDescriptor? Resolved(IServiceCollection services, Type serviceType) =>
        services.LastOrDefault(descriptor => descriptor.ServiceType == serviceType && !descriptor.IsKeyedService);

    /// <summary>Subscribes to the hosting diagnostic listener and captures the first building host.</summary>
    private sealed class HostBuildingCapture : IObserver<DiagnosticListener>, IObserver<KeyValuePair<string, object?>>, IDisposable
    {
        private readonly List<IDisposable> _subscriptions = [];

        // Flows with the entry point's own execution only, so a host another test builds in parallel
        // on another thread is never captured.
        private readonly AsyncLocal<bool> _armed = new();

        public bool Armed { get => _armed.Value; set => _armed.Value = value; }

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
                // Never let the host run: reaching here means the capture below did not fire.
                throw new OperationCanceledException(NotCapturedMessage);
            }

            if (!string.Equals(value.Key, "HostBuilding", StringComparison.Ordinal))
            {
                return;
            }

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

        private void Capture(IServiceCollection services)
        {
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
    }
}
