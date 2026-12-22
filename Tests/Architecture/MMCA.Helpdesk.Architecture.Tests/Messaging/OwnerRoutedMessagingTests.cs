namespace MMCA.Helpdesk.Architecture.Tests.Messaging;

/// <summary>
/// Owner-routed messaging guard, driven by the shared <see cref="OwnerRoutedMessagingTestsBase"/>:
/// every integration event a module publishes and every deferred command it schedules names the
/// entity it belongs with (<c>IEventBus.PublishForAsync&lt;TOwner&gt;</c>,
/// <c>IInternalCommandScheduler.ScheduleForAsync&lt;TOwner&gt;</c>). Once a second module is added,
/// each module keeps its own database in this one host, and an owner-less publish writes its outbox
/// row to the one configured source instead of the database the entity was saved to: a second commit,
/// so a stop between the two keeps the entity change with no event.
/// <para>
/// <see cref="OwnerRoutedMessagingTestsBase.ReviewedOwnerlessCallers"/> is deliberately not
/// overridden, so it stays empty: every module publish here belongs with an entity, and a module an
/// adopter adds later inherits the same rule with nothing to edit.
/// </para>
/// </summary>
public sealed class OwnerRoutedMessagingTests : OwnerRoutedMessagingTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}
