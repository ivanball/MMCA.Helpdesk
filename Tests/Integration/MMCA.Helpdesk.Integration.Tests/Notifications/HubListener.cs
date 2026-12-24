using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.Infrastructure.Notifications;
using MMCA.Helpdesk.Integration.Tests.Infrastructure;

namespace MMCA.Helpdesk.Integration.Tests.Notifications;

/// <summary>
/// One signed-in person's connection to the notification hub of the host under test: a WebSocket that
/// speaks SignalR's JSON protocol (records of JSON, each ended by a separator), so the tier needs no
/// SignalR client package.
/// </summary>
internal sealed class HubListener : IDisposable
{
    private const char RecordEnd = '\u001e';
    private const int InvocationRecord = 1;
    private const int CompletionRecord = 3;

    private static readonly Uri HubAddress = new("ws://localhost/hubs/notifications");

    private readonly WebSocket _socket;
    private readonly Queue<string> _records = new();
    private readonly StringBuilder _partial = new();

    private HubListener(WebSocket socket) => _socket = socket;

    /// <summary>Connects as a signed-in caller and returns once the hub has registered the connection.</summary>
    /// <param name="host">The services of the host under test.</param>
    /// <param name="caller">The signed-in caller.</param>
    /// <param name="cancellationToken">Cancellation token.</param>
    /// <returns>The connected listener.</returns>
    public static async Task<HubListener> ConnectAsync(IServiceProvider host, ApiCaller caller, CancellationToken cancellationToken)
    {
        var client = ((TestServer)host.GetRequiredService<IServer>()).CreateWebSocketClient();
        client.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + caller.Tokens!.Value.AccessToken;

        var listener = new HubListener(await client.ConnectAsync(HubAddress, cancellationToken));
        await listener.SendAsync("""{"protocol":"json","version":1}""", cancellationToken);

        // The hub answers a call only once the connection is registered, so nothing sent after the
        // answer can miss it.
        await listener.SendAsync(
            $$"""{"type":{{InvocationRecord}},"invocationId":"ready","target":"{{NotificationHub.LeaveChannelMethod}}","arguments":["event:1"]}""",
            cancellationToken);
        while (RecordType(await listener.NextAsync(cancellationToken)) != CompletionRecord)
        {
            // The handshake answer, or a keep-alive.
        }

        return listener;
    }

    /// <summary>Reads the messages that arrived before the one with the given title.</summary>
    /// <param name="lastTitle">The title of the message to stop at.</param>
    /// <param name="cancellationToken">Cancellation token.</param>
    /// <returns>The title and body of each message before it, in order.</returns>
    public async Task<IReadOnlyList<string>> MessagesBeforeAsync(string lastTitle, CancellationToken cancellationToken)
    {
        var messages = new List<string>();
        while (true)
        {
            var record = await NextAsync(cancellationToken);
            if (RecordType(record) != InvocationRecord)
            {
                continue;
            }

            using var document = JsonDocument.Parse(record);
            var arguments = document.RootElement.GetProperty("arguments");
            var title = arguments[0].GetString();
            if (string.Equals(title, lastTitle, StringComparison.Ordinal))
            {
                return messages;
            }

            messages.Add(title + ": " + arguments[1].GetString());
        }
    }

    public void Dispose() => _socket.Dispose();

    private static int RecordType(string record)
    {
        using var document = JsonDocument.Parse(record);
        return document.RootElement.TryGetProperty("type", out var type) ? type.GetInt32() : 0;
    }

    private Task SendAsync(string record, CancellationToken cancellationToken) =>
        _socket.SendAsync(Encoding.UTF8.GetBytes(record + RecordEnd), WebSocketMessageType.Text, endOfMessage: true, cancellationToken);

    private async Task<string> NextAsync(CancellationToken cancellationToken)
    {
        var buffer = new byte[4096];
        while (_records.Count == 0)
        {
            var received = await _socket.ReceiveAsync(buffer, cancellationToken);
            received.MessageType.Should().Be(WebSocketMessageType.Text, "the hub keeps the connection open");

            foreach (var character in Encoding.UTF8.GetString(buffer, 0, received.Count))
            {
                if (character != RecordEnd)
                {
                    _partial.Append(character);
                    continue;
                }

                _records.Enqueue(_partial.ToString());
                _partial.Clear();
            }
        }

        return _records.Dequeue();
    }
}
