using System.Security.Claims;
using AngleSharp.Dom;
using AwesomeAssertions;
using Bunit;
using Microsoft.AspNetCore.Components;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Localization;
using MMCA.Common.Testing.UI;
// template:begin notifications
using MMCA.Common.UI.Components.Notifications;
// template:end notifications
using MMCA.Common.UI.Globalization;
using MMCA.Common.UI.Resources;
using MMCA.Common.UI.Services.Auth;
using MMCA.Common.UI.Services.Navigation;
using MMCA.Common.UI.Theme;
using MMCA.Helpdesk.UI.Web.Components.Layout;
using Moq;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.SignIn;

/// <summary>
/// The layout offers a signed-in person a way to sign out, and pressing it ends the session through
/// the framework's sign-out (<see cref="SignOutNavigator"/> over <see cref="IAuthUIService.LogoutAsync"/>).
/// A visitor, who has nothing to end, is not offered it. The theme, theme toggle and culture switcher
/// are replaced by stubs: they are the framework's and are tested there.
/// </summary>
public sealed class SignOutTests : BunitComponentTestBase
{
    private const string SignOutSelector = "button, a";

    private readonly Mock<IAuthUIService> _auth = new();

    public SignOutTests()
    {
        _auth.Setup(a => a.LogoutAsync()).Returns(Task.CompletedTask);
        Services.AddSingleton(_auth.Object);
        Services.AddScoped<SignOutNavigator>();
        ComponentFactories.AddStub<MmcaThemeProviders>();
        ComponentFactories.AddStub<ThemeToggle>();
        ComponentFactories.AddStub<CultureSwitcher>();

        // template:begin notifications
        // The layout's notification listener injects the hub client, which this test does not register;
        // what the listener does is NotificationListenerLayoutTests' subject, not this one's.
        ComponentFactories.AddStub<NotificationListener>();

        // template:end notifications
        // After every Services.Add call: SetRendererInfo freezes the service provider.
        SetRendererInfo(new RendererInfo("Server", isInteractive: true));
    }

    [Fact]
    public void SignedInPerson_IsOfferedSignOut_AndPressingItEndsTheSession()
    {
        var cut = RenderAs<MainLayout>(SignedIn(), parameters => parameters.Add(layout => layout.Body, _ => { }));

        cut.WaitForAssertion(() => SignOutControls(cut).Should().ContainSingle("one sign-out control in the app bar"));
        SignOutControls(cut).Single().Click();

        cut.WaitForAssertion(() => _auth.Verify(a => a.LogoutAsync(), Times.Once, "signing out ends the session the host holds"));
    }

    [Fact]
    public void Visitor_IsNotOfferedSignOut()
    {
        var cut = RenderUnderTest<MainLayout>(parameters => parameters.Add(layout => layout.Body, _ => { }));

        SignOutControls(cut).Should().BeEmpty("a visitor has no session to end");
    }

    private List<IElement> SignOutControls(IRenderedComponent<MainLayout> cut)
    {
        var l = Services.GetRequiredService<IStringLocalizer<SharedResource>>();
        string[] labels = [l["Common.Button.Logout"].Value, "Sign out"];
        return
        [
            .. cut.FindAll(SignOutSelector).Where(element =>
                labels.Contains(element.TextContent.Trim(), StringComparer.OrdinalIgnoreCase)
                || labels.Contains(element.GetAttribute("aria-label") ?? string.Empty, StringComparer.OrdinalIgnoreCase)),
        ];
    }

    private static ClaimsPrincipal SignedIn() =>
        new(new ClaimsIdentity(
            [
                new Claim("sub", "77"),
                new Claim(ClaimTypes.NameIdentifier, "77"),
                new Claim(ClaimTypes.Name, "Signed In Person"),
                new Claim(ClaimTypes.Role, "Member"),
            ],
            authenticationType: "Test",
            ClaimTypes.Name,
            ClaimTypes.Role));
}
