namespace MMCA.Helpdesk.Architecture.Tests.Governance;

/// <summary>
/// The MassTransit ban (ADR-118), driven by the shared <see cref="DependencyVersionTestsBase"/>: it
/// parses THIS repo's <c>Directory.Packages.props</c> (found by walking up from the test output), so a
/// <c>MassTransit*</c> pin fails here even when no project references it yet. The broker transports are
/// framework code behind <c>IMessageBus</c>; a generated app inherits the ban with no extra wiring.
/// </summary>
public sealed class DependencyVersionTests : DependencyVersionTestsBase;
