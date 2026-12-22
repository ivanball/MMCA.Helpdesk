using System.Text.RegularExpressions;
using MMCA.Common.Application.Interfaces.Events;
using MMCA.Common.Infrastructure.Messaging.Broker;
using MMCA.Common.Infrastructure.Messaging.Transports;

namespace MMCA.Helpdesk.Architecture.Tests.Messaging;

/// <summary>
/// The API host's broker wiring. <c>AddBrokerMessaging</c> picks its transport by name from
/// <c>MessageBus:Provider</c> while it registers, so the Azure Service Bus adapter
/// (<c>AddAzureServiceBusTransport()</c>) has to be registered BEFORE it, or a host configured for
/// the deployed transport throws at startup. Read twice: from <c>Program.cs</c> with its code notes
/// removed (the order of the two calls, and the declarations handed to the broker call), and from the
/// host's real composition run with the Service Bus selected, where a wrong order or a missing adapter
/// fails the composition itself.
/// </summary>
public sealed partial class BrokerHostWiringTests
{
    private static readonly string ProgramFile = Path.Combine(
        ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosts", BrokerHostComposition.HostAssemblyName, "Program.cs");

    [Fact]
    public void ApiHost_RegistersTheServiceBusTransport_BeforeTheBrokerCall()
    {
        var code = Code();

        var transport = TransportCall.Match(code);
        var broker = BrokerCall.Match(code);
        transport.Success.Should().BeTrue("the deployed transport is Azure Service Bus, which only AddAzureServiceBusTransport() registers");
        broker.Success.Should().BeTrue("the host wires the broker through AddBrokerMessaging");
        transport.Index.Should().BeLessThan(
            broker.Index,
            "AddBrokerMessaging resolves the transport while it registers, so an adapter registered after it is never found");
    }

    [Fact]
    public void ApiHost_HandsItsConsumerDeclarations_ToTheBrokerCall() =>
        Code().Should().MatchRegex(
            @"AddBrokerMessaging\(\s*[\w.]+\s*,\s*(\w+\.)*BrokerConsumers\.Register\s*\)",
            "a host receives over a broker only the events it declares in the callback, and BrokerConsumers.Register is where the API host declares them");

    [Fact]
    public void ApiHost_ComposesOverTheServiceBus_WhenTheProviderSelectsIt()
    {
        var (services, failure) = BrokerHostComposition.Compose(BrokerHostComposition.ServiceBusSettings);

        failure.Should().BeNull(
            "the host must compose with MessageBus:Provider = {0}, but it threw: {1}",
            BrokerHostComposition.ServiceBusProvider,
            failure?.Message);
        services.Should().NotBeNull("the composition must reach the host build");

        services!.Where(descriptor => descriptor.ServiceType == typeof(IBrokerTransport))
            .Select(descriptor => descriptor.ImplementationInstance)
            .OfType<IBrokerTransport>()
            .Select(transport => transport.Name)
            .Should().Contain(BrokerHostComposition.ServiceBusProvider, "the Service Bus adapter is registered in the host");

        var eventBus = BrokerHostComposition.Resolved(services, typeof(IEventBus));
        eventBus.Should().NotBeNull("the host registers an event bus");
        (eventBus!.ImplementationType?.Name).Should().Be(
            "BrokerEventBus",
            "with a provider configured, published integration events go to the outbox and on to the broker, not in-process");

        var topology = services
            .Where(descriptor => descriptor.ServiceType == typeof(BrokerTopology))
            .Select(descriptor => descriptor.ImplementationInstance)
            .OfType<BrokerTopology>()
            .SingleOrDefault();
        topology.Should().NotBeNull("AddBrokerMessaging registers the host's topology when a provider is configured");
        topology!.Subscriptions.Select(subscription => subscription.EventType).Should().BeEquivalentTo(
            BrokerHostComposition.TopologyOf(BrokerHostComposition.Declarations()).Subscriptions.Select(subscription => subscription.EventType),
            "the host's own broker call is handed BrokerConsumers.Register, so it subscribes exactly what that method declares");
    }

    private static string Code()
    {
        File.Exists(ProgramFile).Should().BeTrue($"the API host's entry point is read from {ProgramFile}");
        var text = File.ReadAllText(ProgramFile);
        return LineNote.Replace(BlockNote.Replace(text, string.Empty), string.Empty);
    }

    [GeneratedRegex(@"\.AddAzureServiceBusTransport\(\s*\)", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex TransportCall { get; }

    [GeneratedRegex(@"\.AddBrokerMessaging\(", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex BrokerCall { get; }

    [GeneratedRegex(@"/\*.*?\*/", RegexOptions.Singleline, matchTimeoutMilliseconds: 1000)]
    private static partial Regex BlockNote { get; }

    [GeneratedRegex(@"//[^\r\n]*", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex LineNote { get; }
}
