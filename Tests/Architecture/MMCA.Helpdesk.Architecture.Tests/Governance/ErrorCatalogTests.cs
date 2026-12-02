using MMCA.Common.Domain.Interfaces;

namespace MMCA.Helpdesk.Architecture.Tests.Governance;

/// <summary>
/// Error-catalog gate, driven by the shared <see cref="ErrorCatalogTestsBase"/>: one literal code means
/// one thing, and a code carries the prefix of the vocabulary that owns it. The module's invariant
/// codes (<c>Ticket.Title.Empty</c>, <c>Ticket.Closed</c>) are namespaced by AGGREGATE, not by module
/// name, and the scan reads the codes handed to the framework's <c>CommonInvariants</c> helpers as well
/// as those built through the <c>Error</c> factories.
/// <para>
/// The prefixes are the aggregate roots the map's module Domain assemblies declare, read rather than
/// listed: the aggregate name is a template rename token, and a module a generated app adds through
/// <c>build/add-module.ps1</c> joins the map with its own aggregate, so a literal list here would fail
/// the first code that module raises.
/// </para>
/// <para>
/// <see cref="ErrorCatalogTestsBase.MinimumErrorCodes"/> stays at the base default of 1 on purpose. The
/// seed reads 4 literal codes today, but the child and status codes sit in template regions that
/// <c>--flat</c> and <c>--no-status</c> drop, and the description code goes with
/// <c>--no-description</c>; the title code is the one every scaffold shape keeps.
/// </para>
/// </summary>
public sealed class ErrorCatalogTests : ErrorCatalogTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    protected override IReadOnlyCollection<string> AllowedCodePrefixes =>
    [
        .. Map.ModuleDomain()
            .SelectMany(assembly => assembly.GetTypes())
            .Where(type => type is { IsClass: true, IsAbstract: false } && typeof(IAggregateRoot).IsAssignableFrom(type))
            .Select(type => type.Name)
            .Distinct(StringComparer.Ordinal),
    ];

    // Contain, not Equal: a module added later brings its own aggregate into the list.
    [Fact]
    public void AllowedCodePrefixes_IncludeTheTicketAggregate() =>
        AllowedCodePrefixes.Should().Contain(
            nameof(MMCA.Helpdesk.Tickets.Domain.Tickets.Ticket),
            "the catalog is namespaced by aggregate, so reading no aggregate root would leave every code unprefixable");
}
