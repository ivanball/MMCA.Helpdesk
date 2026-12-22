using System.Text.RegularExpressions;

namespace MMCA.Helpdesk.Architecture.Tests.Messaging;

/// <summary>
/// The local stack starts a broker at every start and attaches it to the API host, read from the
/// AppHost's source text with its code notes removed, so no orchestrator starts. The framework's
/// selector <c>AddSelectedBroker(variable, sqlServer)</c> starts RabbitMQ, or the Azure Service Bus
/// emulator (which keeps its state in the SQL Server resource) when the app's selector variable
/// <c>HELPDESK_BROKER</c> reads <c>servicebus</c>; the attach delegate it returns goes to the API host
/// through <c>WithSelectedBroker</c>, which sets the provider and the connection the host reads.
/// </summary>
public sealed partial class BrokerAppHostTests
{
    [Fact]
    public void AppHost_StartsTheSelectedBroker_ReadingTheAppsVariable_OnTheSqlServer()
    {
        var code = AppHostCode();

        var sqlServer = SqlServerResource.Match(code);
        sqlServer.Success.Should().BeTrue("the AppHost declares the SQL Server resource the Service Bus emulator keeps its state in");

        var selector = Selector.Match(code);
        selector.Success.Should().BeTrue(
            "the AppHost starts its broker with builder.AddSelectedBroker(\"HELPDESK_BROKER\", <the SQL Server resource>) and keeps the attach delegate it returns");
        selector.Groups["sql"].Value.Should().Be(
            sqlServer.Groups["name"].Value,
            "the emulator keeps its state in the SQL Server resource the AppHost declares");
    }

    [Fact]
    public void AppHost_AttachesTheSelectedBroker_ToTheApiHost()
    {
        var code = AppHostCode();

        var selector = Selector.Match(code);
        selector.Success.Should().BeTrue("the attach delegate comes from AddSelectedBroker");
        var web = ApiHostResource.Match(code);
        web.Success.Should().BeTrue("the AppHost declares the API host as the \"web\" project resource");

        var attach = selector.Groups["attach"].Value;
        var attached = code.Split(';')
            .Where(statement => Regex.IsMatch(statement, $@"\.WithSelectedBroker\(\s*{Regex.Escape(attach)}\s*\)", RegexOptions.None, TimeSpan.FromSeconds(1)))
            .ToList();
        attached.Should().ContainSingle("the API host takes the selected broker once, through WithSelectedBroker({0})", attach);
        attached[0].Should().MatchRegex(
            $@"^\s*({Regex.Escape(web.Groups["name"].Value)}\b|var\s+{Regex.Escape(web.Groups["name"].Value)}\s*=)",
            "WithSelectedBroker belongs on the API host resource ({0}), the host that publishes and consumes integration events",
            web.Groups["name"].Value);
    }

    private static string AppHostCode()
    {
        var hosting = Path.Combine(ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosting");
        var appHost = Directory.Exists(hosting)
            ? Directory.GetFiles(hosting, "Program.cs", SearchOption.AllDirectories)
                .SingleOrDefault(path => Path.GetFileName(Path.GetDirectoryName(path))!.EndsWith(".AppHost", StringComparison.Ordinal))
            : null;
        appHost.Should().NotBeNull("a broker runs in the local stack, so the solution has an AppHost under {0}", hosting);

        var text = File.ReadAllText(appHost!);
        return LineNote.Replace(BlockNote.Replace(text, string.Empty), string.Empty);
    }

    [GeneratedRegex(@"var\s+(?<name>\w+)\s*=\s*builder\.AddSqlServer\(", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex SqlServerResource { get; }

    [GeneratedRegex(@"var\s+(?<attach>\w+)\s*=\s*builder\.AddSelectedBroker\(\s*""HELPDESK_BROKER""\s*,\s*(?<sql>\w+)\s*\)", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex Selector { get; }

    [GeneratedRegex(@"var\s+(?<name>\w+)\s*=\s*builder\.AddDotnetProject\(\s*""web""", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex ApiHostResource { get; }

    [GeneratedRegex(@"/\*.*?\*/", RegexOptions.Singleline, matchTimeoutMilliseconds: 1000)]
    private static partial Regex BlockNote { get; }

    [GeneratedRegex(@"//[^\r\n]*", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex LineNote { get; }
}
