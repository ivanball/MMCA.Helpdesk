using MMCA.Common.Infrastructure.Messaging.Broker;
using MMCA.Helpdesk.Tickets.Shared.Tickets.IntegrationEvents;

namespace MMCA.Helpdesk.Web.Hosting;

/// <summary>
/// The integration events this host consumes over a message broker. <c>Program.cs</c> hands
/// <see cref="Register"/> to <c>AddBrokerMessaging</c>, which reads it only when a broker provider is
/// configured (the local stack and the deploy recipe configure one; the headless tests and the
/// integration tier do not, so their events stay in-process and this is never called).
/// </summary>
/// <remarks>
/// Over a broker a host receives only the events it declares here: an event a module handles but this
/// method leaves out is published to a topic nobody reads, with no error anywhere. So there is one
/// line per integration event a module of this app handles, and <c>BrokerConsumerCoverageTests</c>
/// fails when one is missing. <c>build/add-module.ps1</c> adds the line for a module it adds.
/// </remarks>
internal static class BrokerConsumers
{
    /// <summary>Declares one consumer per integration event a module of this app handles.</summary>
    /// <param name="consumers">The builder <c>AddBrokerMessaging</c> passes in.</param>
    public static void Register(IBrokerConsumerBuilder consumers)
    {
        ArgumentNullException.ThrowIfNull(consumers);

        consumers.RegisterIntegrationEventConsumer<TicketOpenedIntegrationEvent>();
    }
}
