namespace MMCA.Helpdesk.Architecture.Tests;

/// <summary>
/// Anonymous-endpoint gate: every <c>[AllowAnonymous]</c> in this app's own presentation layer must
/// be a reviewed entry in <see cref="AllowedAnonymousEndpoints"/>, so an endpoint cannot lose its
/// authorization gate unnoticed. The rule bodies live once in MMCA.Common.Testing.Architecture; this
/// subclass supplies only the assemblies, the allow-list, and the non-vacuity floor.
/// <para>
/// template:begin signInSwapAlso
/// The scan covers this app's own API assemblies, not the framework's: MMCA.Common gates its own
/// anonymous surface (the credential-exchange actions) in its own subclass, and the base reads
/// attributes DeclaredOnly, so an inherited framework action is never re-reported here. The Blazor
/// host under Source/Hosts/UI is out of scope because this test project references the module layers
/// only, matching every other fitness function here; the UI host's own tests check its pages.
/// template:end signInSwapAlso
/// </para>
/// </summary>
public sealed class AnonymousEndpointTests : AnonymousEndpointTestsBase
{
    // template:begin signInSwap
    protected override IReadOnlyCollection<Assembly> TargetAssemblies =>
    [
        typeof(MMCA.Helpdesk.Tickets.API.Controllers.TicketsController).Assembly,
        typeof(MMCA.Helpdesk.Identity.API.Controllers.AuthController).Assembly,
    ];

    protected override IReadOnlyCollection<string> AllowedAnonymousEndpoints =>
    [
        // The sign-in surface and nothing else: a visitor with no token registers, signs in, or
        // trades an expired access token plus its refresh token for a new pair. The Identity
        // controller is [Authorize] as a type and re-declares these three actions as anonymous
        // overrides, so each is a reviewed entry here. Every Tickets controller requires a
        // signed-in caller now that the app has an issuer.
        "MMCA.Helpdesk.Identity.API.Controllers.AuthController.RegisterAsync",
        "MMCA.Helpdesk.Identity.API.Controllers.AuthController.LoginAsync",
        "MMCA.Helpdesk.Identity.API.Controllers.AuthController.RefreshAsync",
    ];

    // The exact count: three Tickets controller types (tickets, audit history, webhook subscriptions)
    // and the Identity Auth controller, and no routable components in either API assembly. A renamed
    // or missing assembly would make the allow-list check vacuous, so the floor fails first.
    protected override int MinimumScannedTypes => 4;

    // The stricter half of the gate (SEC-ADC-03), opted into here because this app passes it: the
    // allow-list above can only see an endpoint that CARRIES [AllowAnonymous], so an endpoint
    // carrying no authorization attribute at all (exactly the shape a forgotten [Authorize]
    // produces) is invisible to it. With this on, every controller and routable page in the scanned
    // assemblies must declare a decision or be listed in EndpointsWithoutAuthorizationAttribute, which
    // is deliberately left empty here. On controllers the host's fallback authorization policy
    // (Web/Program.cs) closes the same hole at run time; for a routable page, gated by
    // AuthorizeRouteView, which ignores the fallback policy, this test IS the control.
    protected override bool RequireExplicitAuthorizationDecision => true;
    // template:end signInSwap
}
