using System.Text.Json;
using AwesomeAssertions;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.Application.Interfaces.Events;
using MMCA.Common.Application.Interfaces.Infrastructure.Notifications;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.Create;
using MMCA.Helpdesk.Tickets.Domain.Tickets;
using MMCA.Helpdesk.Tickets.Domain.Tickets.DomainEvents;

namespace MMCA.Helpdesk.Tickets.Application.Tests.Notifications;

/// <summary>
/// The worked example of a live message: when the status of a ticket changes, the person who raised
/// it (its requester) is sent one on-screen message through the framework's
/// <see cref="IPushNotificationSender"/>, naming the ticket by its title and its new status. Nothing
/// is sent for any other change, and nothing to anyone else.
/// <para>
/// The handler is <c>NotifyRequesterOfStatusChangeHandler</c> in the Tickets application project
/// (<c>Tickets/DomainEventHandlers</c>), a handler of the existing <see cref="TicketChanged"/> domain
/// event. It is found by name among the handlers the module's own registration
/// (<c>AddModuleTicketsApplication</c>) resolves, so this project builds before it exists and the
/// convention scan is proven to pick it up. The events are the ones the aggregate itself raises, never
/// built by hand: whatever <see cref="TicketChanged"/> gains to say that the STATUS changed, to which
/// status, on whose ticket and under which title, these tests read it through the aggregate.
/// </para>
/// <para>
/// No database and no unit of work: the container holds the module's registrations, a logger and the
/// recording sender only, so the event itself has to carry what the message needs.
/// </para>
/// </summary>
public sealed class RequesterStatusNotificationTests : IAsyncDisposable
{
    private const string HandlerTypeName =
        "MMCA.Helpdesk.Tickets.Application.Tickets.DomainEventHandlers.NotifyRequesterOfStatusChangeHandler";

    private const UserIdentifierType RequesterId = 42;
    private const string TicketTitle = "Printer on the third floor is jammed";

    // The framework's outbox serializes events with default options (OutboxMessage.SerializerOptions).
    private static readonly JsonSerializerOptions OutboxSerializerOptions = new();

    private readonly RecordingPushSender _sender = new();
    private readonly ServiceProvider _provider;
    private readonly AsyncServiceScope _scope;

    public RequesterStatusNotificationTests()
    {
        var services = new ServiceCollection();
        services.AddLogging();
        services.AddSingleton<IPushNotificationSender>(_sender);
        services.AddModuleTicketsApplication();

        _provider = services.BuildServiceProvider();
        _scope = _provider.CreateAsyncScope();
    }

    // N1. The requester is told when the status changes.
    [Fact]
    public async Task AStatusChange_SendsTheRequesterOneMessage_NamingTheTicketAndItsNewStatus()
    {
        var handler = NotifyHandler();
        var ticket = await NewTicketAsync();
        ticket.ChangeStatus(TicketLifecycle.Resolved).IsSuccess.Should().BeTrue();

        await DispatchAsync(handler, ticket);

        var message = _sender.ToUser.Should().ContainSingle("one status change is one message").Which;
        message.UserId.Should().Be(RequesterId, "the message goes to the person who raised the ticket");
        (message.Title + " " + message.Body).Should().Contain(TicketTitle, "the message names the ticket by its title")
            .And.Contain(TicketLifecycle.Resolved.Name, "the message names the new status");
        NobodyElseIsSentAnything();
    }

    [Theory]
    [InlineData("InProgress")]
    [InlineData("Closed")]
    public async Task EveryNewStatus_IsNamedInTheMessage(string statusName)
    {
        var handler = NotifyHandler();
        var status = StatusNamed(statusName);
        var ticket = await NewTicketAsync();
        ticket.ChangeStatus(status).IsSuccess.Should().BeTrue();

        await DispatchAsync(handler, ticket);

        var message = _sender.ToUser.Should().ContainSingle().Which;
        message.UserId.Should().Be(RequesterId);
        (message.Title + " " + message.Body).Should().Contain(status.Name, "the message names the status the ticket moved to");
        NobodyElseIsSentAnything();
    }

    [Fact]
    public async Task EachStatusChange_IsItsOwnMessage()
    {
        var handler = NotifyHandler();
        var ticket = await NewTicketAsync();
        ticket.ChangeStatus(TicketLifecycle.InProgress).IsSuccess.Should().BeTrue();
        ticket.ChangeStatus(TicketLifecycle.Resolved).IsSuccess.Should().BeTrue();

        await DispatchAsync(handler, ticket);

        _sender.ToUser.Should().HaveCount(2, "two status changes are two messages");
        _sender.ToUser.Should().OnlyContain(message => message.UserId == RequesterId);
        (_sender.ToUser[1].Title + " " + _sender.ToUser[1].Body).Should().Contain(TicketLifecycle.Resolved.Name);
        NobodyElseIsSentAnything();
    }

    // N2. Nothing is sent for a change that is not a status change.
    [Theory]
    [InlineData("details")]
    // template:begin child
    [InlineData("child")]
    // template:end child
    [InlineData("deletion")]
    public async Task AChangeThatIsNotAStatusChange_SendsNothing(string change)
    {
        var handler = NotifyHandler();
        var ticket = await NewTicketAsync();
        var result = change switch
        {
            "details" => ticket.UpdateDetails("Printer on the fourth floor is jammed", "It shows error 42."),
            // template:begin child
            "child" => ticket.AddComment(null, "Tried turning it off and on.", 7),
            // template:end child
            "deletion" => ticket.Delete(),
            _ => throw new ArgumentOutOfRangeException(nameof(change), change, "Unknown change."),
        };
        result.IsSuccess.Should().BeTrue();
        ticket.DomainEvents.OfType<TicketChanged>().Should().NotBeEmpty("the change raises TicketChanged, which the handler receives");

        await DispatchAsync(handler, ticket);

        _sender.ToUser.Should().BeEmpty("only a status change tells the requester");
        NobodyElseIsSentAnything();
    }

    [Fact]
    public async Task SettingTheStatusItAlreadyHas_SendsNothing()
    {
        var handler = NotifyHandler();
        var ticket = await NewTicketAsync();

        ticket.ChangeStatus(TicketLifecycle.Open).IsSuccess.Should().BeTrue();
        await DispatchAsync(handler, ticket);

        _sender.ToUser.Should().BeEmpty("the status did not change, so there is nothing to tell");
        NobodyElseIsSentAnything();
    }

    [Fact]
    public async Task AnEditAndAStatusChangeTogether_SendOneMessage_UnderTheCurrentTitle()
    {
        const string newTitle = "Printer on the fourth floor is jammed";
        var handler = NotifyHandler();
        var ticket = await NewTicketAsync();
        ticket.UpdateDetails(newTitle, "It shows error 42.").IsSuccess.Should().BeTrue();
        ticket.ChangeStatus(TicketLifecycle.InProgress).IsSuccess.Should().BeTrue();

        await DispatchAsync(handler, ticket);

        var message = _sender.ToUser.Should().ContainSingle("the edit tells nobody; the status change tells the requester once").Which;
        (message.Title + " " + message.Body).Should().Contain(newTitle, "the ticket is named as it is called when its status changes");
        NobodyElseIsSentAnything();
    }

    // N3. A failing send does not fail the status change.
    [Fact]
    public async Task AFailedSend_LeavesTheStatusChanged_AndPropagatesSoTheOutboxCanRunItAgain()
    {
        var handler = NotifyHandler();
        var hubDown = new InvalidOperationException("The notification hub is unreachable.");
        _sender.Failure = hubDown;
        var ticket = await NewTicketAsync();

        var changed = ticket.ChangeStatus(TicketLifecycle.Resolved);
        var send = () => DispatchAsync(handler, ticket);

        changed.IsSuccess.Should().BeTrue("the change is made on the aggregate, before and apart from any message");
        ticket.Status.Should().Be(TicketLifecycle.Resolved);
        (await send.Should().ThrowAsync<InvalidOperationException>(
                "a handler that swallowed the failure would have its outbox row marked processed and the message would be lost; the framework catches it after the commit"))
            .Which.Should().BeSameAs(hubDown, "the sender's own failure reaches the dispatcher unchanged");
    }

    [Fact]
    public async Task TheStatusChangeEvent_SurvivesTheOutboxRoundTrip_SoARunAgainSendsTheSameMessage()
    {
        var handler = NotifyHandler();
        var ticket = await NewTicketAsync();
        ticket.ChangeStatus(TicketLifecycle.Resolved).IsSuccess.Should().BeTrue();
        var raised = ticket.DomainEvents.OfType<TicketChanged>().Single();

        // The outbox stores an event as JSON under default serializer options and reads it back by its
        // type when the processor runs it again.
        var stored = JsonSerializer.Serialize(raised, raised.GetType(), OutboxSerializerOptions);
        var readBack = (TicketChanged)JsonSerializer.Deserialize(stored, raised.GetType(), OutboxSerializerOptions)!;
        await handler.HandleAsync(raised, TestContext.Current.CancellationToken);
        await handler.HandleAsync(readBack, TestContext.Current.CancellationToken);

        _sender.ToUser.Should().HaveCount(2);
        _sender.ToUser[1].Should().Be(_sender.ToUser[0], "the event read back from the outbox carries everything the first send used");
    }

    // N4. The handler is a singleton, so it holds no sender: each send takes one from a scope of its own.
    [Fact]
    public async Task EachSend_TakesTheSenderFromAScopeOfItsOwn()
    {
        var senders = new List<RecordingPushSender>();
        var services = new ServiceCollection();
        services.AddLogging();
        services.AddScoped<IPushNotificationSender>(_ =>
        {
            var sender = new RecordingPushSender();
            senders.Add(sender);
            return sender;
        });
        services.AddModuleTicketsApplication();
        await using var provider = services.BuildServiceProvider(validateScopes: true);
        var handler = NotifyHandler(provider);
        var ticket = await NewTicketAsync();
        ticket.ChangeStatus(TicketLifecycle.InProgress).IsSuccess.Should().BeTrue();
        ticket.ChangeStatus(TicketLifecycle.Resolved).IsSuccess.Should().BeTrue();

        await DispatchAsync(handler, ticket);

        senders.Should().HaveCount(2, "a sender kept between two status changes would keep the first one's scope");
        senders.Should().OnlyContain(sender => sender.ToUser.Count == 1, "each status change is sent through its own sender");
    }

    public async ValueTask DisposeAsync()
    {
        await _scope.DisposeAsync();
        await _provider.DisposeAsync();
    }

    private static TicketLifecycle StatusNamed(string name) =>
        new[] { TicketLifecycle.Open, TicketLifecycle.InProgress, TicketLifecycle.Resolved, TicketLifecycle.Closed }
            .Single(status => string.Equals(status.Name, name, StringComparison.Ordinal));

    /// <summary>
    /// Builds the ticket through the module's own create mapper, as the status handler tests do.
    /// </summary>
    /// <returns>A new, open ticket raised by <see cref="RequesterId"/>.</returns>
    private static async Task<Ticket> NewTicketAsync()
    {
        var created = await new TicketCreateRequestMapper().CreateEntityAsync(
            new TicketCreateRequest
            {
                Title = TicketTitle,
                // template:begin description
                Description = "It shows error 41.",
                // template:end description
                RequesterUserId = RequesterId,
            },
            TestContext.Current.CancellationToken);

        return created.Value!;
    }

    /// <summary>Dispatches every <see cref="TicketChanged"/> the ticket raised, in order, to the handler.</summary>
    private static async Task DispatchAsync(IDomainEventHandler<TicketChanged> handler, Ticket ticket)
    {
        foreach (var domainEvent in ticket.DomainEvents.OfType<TicketChanged>().ToList())
        {
            await handler.HandleAsync(domainEvent, TestContext.Current.CancellationToken);
        }
    }

    private IDomainEventHandler<TicketChanged> NotifyHandler() => NotifyHandler(_scope.ServiceProvider);

    private static IDomainEventHandler<TicketChanged> NotifyHandler(IServiceProvider services)
    {
        var handler = services.GetServices<IDomainEventHandler<TicketChanged>>()
            .SingleOrDefault(candidate => string.Equals(candidate.GetType().FullName, HandlerTypeName, StringComparison.Ordinal));

        handler.Should().NotBeNull(
            "the Tickets module registers {0} as a handler of the TicketChanged domain event through its convention scan",
            HandlerTypeName);
        return handler;
    }

    private void NobodyElseIsSentAnything()
    {
        _sender.ToUsers.Should().BeEmpty("the message goes to one person, never to a list");
        _sender.Broadcasts.Should().BeEmpty("the message is never broadcast");
    }
}
