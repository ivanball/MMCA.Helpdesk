using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using MMCA.Common.Application.DomainEvents;
using MMCA.Common.Application.Interfaces.Infrastructure.Notifications;
using MMCA.Helpdesk.Tickets.Domain.Tickets.DomainEvents;

namespace MMCA.Helpdesk.Tickets.Application.Tickets.DomainEventHandlers;

/// <summary>
/// The worked example of a live message: when the status of a ticket changes, its requester is sent
/// one on-screen message naming the ticket and its new status, through the framework's
/// <see cref="IPushNotificationSender"/> (the SignalR sender when the host calls
/// <c>AddPushNotifications</c>). The module scan registers event handlers as singletons, so this one
/// holds no sender: each send opens a scope and takes the sender from it.
/// template:begin tenancy
/// That scope runs in the tenant of the one that saved the change, so the sender addresses the
/// requester in the ticket's own tenant.
/// template:end tenancy
/// Every other <see cref="TicketChanged"/> carries no new status and sends nothing. The event carries
/// everything the message needs, so nothing is read back from a repository.
/// <para>
/// A failed send propagates (<see cref="SafeDomainEventHandler{TDomainEvent}"/> logs it first): the
/// status change is already saved, and the framework catches the failure after the commit, so the
/// outbox can run the event again. Auto-discovered by the module scan, beside
/// <see cref="TicketChangedAuditHandler"/>.
/// </para>
/// </summary>
public sealed class NotifyRequesterOfStatusChangeHandler(
    IServiceScopeFactory scopeFactory,
    ILogger<NotifyRequesterOfStatusChangeHandler> logger)
    : SafeDomainEventHandler<TicketChanged>(logger)
{
    /// <inheritdoc />
    protected override async Task HandleSafelyAsync(TicketChanged domainEvent, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(domainEvent);

        if (domainEvent is not { NewStatus: { } newStatus, RequesterUserId: { } requesterUserId })
        {
            return;
        }

        await using var scope = scopeFactory.CreateAsyncScope();
        await scope.ServiceProvider.GetRequiredService<IPushNotificationSender>().SendToUserAsync(
            requesterUserId,
            "Ticket status changed",
            $"Your ticket \"{domainEvent.Title}\" is now {newStatus}.",
            cancellationToken: cancellationToken);
    }
}
