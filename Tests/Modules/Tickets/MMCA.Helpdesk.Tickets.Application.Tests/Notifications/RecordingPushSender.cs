using System.Diagnostics.CodeAnalysis;
using MMCA.Common.Application.Interfaces.Infrastructure.Notifications;

namespace MMCA.Helpdesk.Tickets.Application.Tests.Notifications;

/// <summary>
/// An <see cref="IPushNotificationSender"/> that records every call instead of reaching a hub, split by
/// the three ways of sending, so a test can tell one person's message from a send to many or a
/// broadcast. Set <see cref="Failure"/> to make every call throw it, as a hub that is down would.
/// </summary>
[SuppressMessage(
    "Critical Code Smell",
    "S927:Parameter names should match base declaration and other partial definitions",
    Justification = "A generated app may have renamed the aggregate's main text property, and that rename reaches these parameters while the framework's interface keeps its own word.")]
internal sealed class RecordingPushSender : IPushNotificationSender
{
    /// <summary>Gets the messages sent to one person.</summary>
    public List<SentMessage> ToUser { get; } = [];

    /// <summary>Gets the messages sent to several people at once, one entry per call.</summary>
    public List<(IReadOnlyList<UserIdentifierType> UserIds, string Title, string Body)> ToUsers { get; } = [];

    /// <summary>Gets the messages broadcast to every connection.</summary>
    public List<(string Title, string Body)> Broadcasts { get; } = [];

    /// <summary>Gets or sets the exception every call throws, or null to record the call.</summary>
    public Exception? Failure { get; set; }

    /// <inheritdoc />
    public Task SendToUserAsync(UserIdentifierType userId, string title, string body, Dictionary<string, string>? metadata = null, CancellationToken cancellationToken = default)
    {
        if (Failure is not null)
        {
            return Task.FromException(Failure);
        }

        ToUser.Add(new SentMessage(userId, title, body));
        return Task.CompletedTask;
    }

    /// <inheritdoc />
    public Task SendToUsersAsync(IEnumerable<UserIdentifierType> userIds, string title, string body, Dictionary<string, string>? metadata = null, CancellationToken cancellationToken = default)
    {
        if (Failure is not null)
        {
            return Task.FromException(Failure);
        }

        ToUsers.Add(([.. userIds], title, body));
        return Task.CompletedTask;
    }

    /// <inheritdoc />
    public Task BroadcastAsync(string title, string body, Dictionary<string, string>? metadata = null, CancellationToken cancellationToken = default)
    {
        if (Failure is not null)
        {
            return Task.FromException(Failure);
        }

        Broadcasts.Add((title, body));
        return Task.CompletedTask;
    }

    /// <summary>One message sent to one person.</summary>
    /// <param name="UserId">The person it was sent to.</param>
    /// <param name="Title">Its title.</param>
    /// <param name="Body">Its body.</param>
    internal sealed record SentMessage(UserIdentifierType UserId, string Title, string Body);
}
