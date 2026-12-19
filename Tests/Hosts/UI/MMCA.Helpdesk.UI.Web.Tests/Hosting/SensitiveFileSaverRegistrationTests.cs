using AwesomeAssertions;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.UI.Services.Capabilities.Files;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// The UI host can save a file: a page that injects <see cref="ISensitiveFileSaver"/> gets the browser
/// implementation, which hands the bytes to the visitor's browser. The framework's default is the null
/// saver, which presents nothing, so a host that only takes the defaults renders an export button that
/// silently does nothing.
/// </summary>
/// <remarks>
/// Resolved from the real host's container, the way a page's <c>@inject</c> resolves it: from a
/// request scope, because the browser saver is scoped to the circuit.
/// </remarks>
public sealed class SensitiveFileSaverRegistrationTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    [Fact]
    public async Task Host_ResolvesTheBrowserFileSaver_NotTheNullOne()
    {
        await using var scope = factory.Services.CreateAsyncScope();

        var saver = scope.ServiceProvider.GetService<ISensitiveFileSaver>();

        saver.Should().NotBeNull("a page that injects the saver fails to render when the host registers none");
        saver.Should().NotBeOfType<NullSensitiveFileSaver>(
            "the null saver reports every save as not done, so an export would never reach the visitor");
        saver.Should().BeOfType<BrowserSensitiveFileSaver>(
            "the UI host is a browser head, so a page saves through the visitor's browser");
    }
}
