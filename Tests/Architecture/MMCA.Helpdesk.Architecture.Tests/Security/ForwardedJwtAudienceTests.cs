namespace MMCA.Helpdesk.Architecture.Tests.Security;

/// <summary>
/// Fail-closed audience guard (ADR-004), driven by the shared <see cref="ForwardedJwtAudienceTestsBase"/>:
/// the API host's <c>AddForwardedJwtBearer</c> call passes its audience through
/// <c>JwtAudience.RequireConfigured(...)</c> with no <c>??</c> fallback, so a host given an Identity
/// authority but no <c>Jwt:Audience</c> fails at startup instead of validating against a hard-coded
/// default.
/// </summary>
/// <remarks>
/// The call sits in the issuer branch of <c>Web/Program.cs</c>, which this issuer-less seed does not
/// take at run time; the rule reads the source text, so the branch is held to the same shape before
/// the first adopter turns it on.
/// </remarks>
public sealed class ForwardedJwtAudienceTests : ForwardedJwtAudienceTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    // The one API host. A later module joins that host rather than adding one, so the floor holds for
    // every scaffold shape.
    protected override int MinimumForwardedJwtHosts => 1;
}
