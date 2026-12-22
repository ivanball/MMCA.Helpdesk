using System.Security.Claims;
using AwesomeAssertions;
using Bunit;
using Microsoft.AspNetCore.Components;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.Testing.UI;
using MMCA.Common.UI.Components.Notifications;
using MMCA.Common.UI.Globalization;
using MMCA.Common.UI.Services.Auth;
using MMCA.Common.UI.Services.Navigation;
using MMCA.Common.UI.Theme;
using MMCA.Helpdesk.UI.Web.Components.Layout;
using Moq;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Notifications;

/// <summary>
/// The main layout listens for live messages on behalf of a signed-in person, and only for them: it
/// renders the framework's <see cref="NotificationListener"/>, which opens the hub connection, for a
/// signed-in person and not for a visitor, so the sign-in pages open no hub connection. The layout is
/// rendered with bUnit, as <c>SignOutTests</c> renders it, with the listener replaced by a marker stub
/// so no connection is ever attempted; the theme, theme toggle and culture switcher are stubbed as
/// there.
/// </summary>
public sealed class NotificationListenerLayoutTests : BunitComponentTestBase
{
    private const string ListenerMarker = "notification-listener-stub";

    public NotificationListenerLayoutTests()
    {
        var auth = new Mock<IAuthUIService>();
        auth.Setup(a => a.LogoutAsync()).Returns(Task.CompletedTask);
        Services.AddSingleton(auth.Object);
        Services.AddScoped<SignOutNavigator>();
        ComponentFactories.AddStub<MmcaThemeProviders>();
        ComponentFactories.AddStub<ThemeToggle>();
        ComponentFactories.AddStub<CultureSwitcher>();
        ComponentFactories.AddStub<NotificationListener>($"<span data-test=\"{ListenerMarker}\"></span>");

        // After every Services.Add call: SetRendererInfo freezes the service provider.
        SetRendererInfo(new RendererInfo("Server", isInteractive: true));
    }

    [Fact]
    public void SignedInPerson_GetsTheNotificationListener()
    {
        var cut = RenderAs<MainLayout>(SignedIn(), parameters => parameters.Add(layout => layout.Body, _ => { }));

        cut.WaitForAssertion(() => cut.FindAll($"[data-test='{ListenerMarker}']").Should().ContainSingle(
            "one listener per signed-in page turns a live message into a toast"));
    }

    [Fact]
    public void Visitor_GetsNoNotificationListener()
    {
        var cut = RenderUnderTest<MainLayout>(parameters => parameters.Add(layout => layout.Body, _ => { }));

        cut.FindAll($"[data-test='{ListenerMarker}']").Should().BeEmpty(
            "a visitor has no messages and no token, so the sign-in pages must not open a hub connection");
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
