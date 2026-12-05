using MMCA.Common.Testing.Conformance;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// The UI host emits the hardened security response headers, <c>Strict-Transport-Security</c>
/// included, driven by the shared <see cref="SecurityHeadersTestsBase"/>. The UI is the origin a
/// browser actually loads, so it carries its own headers rather than relying on the API host's: a
/// pipeline change that drops <c>UseCommonSecurityHeaders</c> fails here.
/// </summary>
public sealed class SecurityHeadersTests(HelpdeskUiHostApplicationFactory factory)
    : SecurityHeadersTestsBase, IClassFixture<HelpdeskUiHostApplicationFactory>
{
    protected override HttpClient CreateClient() => factory.CreateClient();
}
