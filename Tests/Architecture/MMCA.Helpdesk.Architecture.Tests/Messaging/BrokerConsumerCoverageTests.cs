namespace MMCA.Helpdesk.Architecture.Tests.Messaging;

/// <summary>
/// Over a broker a host receives only the integration events it declares in the callback it hands to
/// <c>AddBrokerMessaging</c>; an event it handles but does not declare is published to a topic nobody
/// reads, with no error anywhere. So every closed <c>IIntegrationEventHandler&lt;TEvent&gt;</c> in a
/// module application assembly of the architecture map needs a consumer for <c>TEvent</c> in the API
/// host's <c>BrokerConsumers.Register</c>, proven by running that method against a real
/// <c>AddBrokerMessaging</c> call over the Service Bus transport and reading the topology it registers.
/// A module added later with an event nobody declares fails here.
/// </summary>
public sealed class BrokerConsumerCoverageTests
{
    [Fact]
    public void EveryHandledIntegrationEvent_HasABrokerConsumer()
    {
        var handled = BrokerHostComposition.HandledEvents();
        handled.Should().NotBeEmpty(
            "the scan must find at least one handled integration event in the module application assemblies, or this test passes having compared nothing");

        var topology = BrokerHostComposition.TopologyOf(BrokerHostComposition.Declarations());
        var consumed = topology.Subscriptions.Select(subscription => subscription.EventType).ToHashSet();

        var missing = handled.Where(type => !consumed.Contains(type)).Select(type => type.FullName).ToList();
        missing.Should().BeEmpty(
            "every integration event a module handles must be declared in BrokerConsumers.Register (RegisterIntegrationEventConsumer<TEvent>()), or over a broker its handler never runs: {0}",
            string.Join(", ", missing));
    }
}
