using Microsoft.AspNetCore.Mvc.Testing;
using MMCA.Common.Testing.Conformance.UiHost;
using MMCA.Common.UI.Web.Hardening;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// The UI host's own-host hardening (ADR-088): the ceiling on concurrently ACTIVE Blazor circuits is
/// registered as a singleton, and the edge rate limiter is registered and rejects with 429. The
/// framework's disconnected-circuit retention bounds only circuits that already dropped, so without the
/// ceiling an unauthenticated loop over the negotiate endpoint accumulates live render state until the
/// process restarts; without the limiter a flood reaches the Blazor pipeline unmetered.
/// </summary>
/// <remarks>
/// The handler, the limiter and their behaviour are the framework's and are tested in
/// MMCA.Common.UI.Web.Tests; the registration facts come from
/// <see cref="UiHostHardeningTestsBase{TEntryPoint, TCircuitCeiling}"/>. What this class answers is
/// that THIS host wires them up.
/// </remarks>
public sealed class UiHostHardeningTests(HelpdeskUiHostApplicationFactory factory)
    : UiHostHardeningTestsBase<Program, BoundedCircuitHandler>, IClassFixture<HelpdeskUiHostApplicationFactory>
{
    protected override WebApplicationFactory<Program> Factory => factory;
}
