using System.Collections.Concurrent;
using System.Globalization;
using Microsoft.Extensions.Logging;

namespace MMCA.Helpdesk.Identity.Application.Tests.Support;

/// <summary>One log entry: its level, category, rendered message, every structured value and any exception text.</summary>
internal sealed record LogEntry(LogLevel Level, string Category, string Message, IReadOnlyList<string> Values, string? Exception)
{
    /// <summary>Gets everything the entry would put in a log sink, as one string.</summary>
    public string AllText => string.Join(" | ", [Category, Message, .. Values, Exception ?? string.Empty]);
}

/// <summary>Records every log entry written through any logger it creates.</summary>
internal sealed class RecordingLoggerProvider : ILoggerProvider
{
    private readonly ConcurrentQueue<LogEntry> _entries = new();

    public IReadOnlyList<LogEntry> Entries => [.. _entries];

    public ILogger CreateLogger(string categoryName) => new RecordingLogger(categoryName, _entries);

    public void Dispose()
    {
    }

    private sealed class RecordingLogger(string category, ConcurrentQueue<LogEntry> entries) : ILogger
    {
        public IDisposable? BeginScope<TState>(TState state)
            where TState : notnull => null;

        public bool IsEnabled(LogLevel logLevel) => true;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
        {
            ArgumentNullException.ThrowIfNull(formatter);
            List<string> values = [];
            if (state is IEnumerable<KeyValuePair<string, object?>> pairs)
            {
                values.AddRange(pairs.Select(pair => pair.Key + "=" + Convert.ToString(pair.Value, CultureInfo.InvariantCulture)));
            }

            entries.Enqueue(new LogEntry(logLevel, category, formatter(state, exception), values, exception?.ToString()));
        }
    }
}
