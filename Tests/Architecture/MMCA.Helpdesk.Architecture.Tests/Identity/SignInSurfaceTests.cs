using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Routing;
using MMCA.Common.API.Controllers;
using MMCA.Helpdesk.Identity.API.Controllers;

namespace MMCA.Helpdesk.Architecture.Tests.Identity;

/// <summary>
/// The sign-in surface of the API: the Identity <see cref="AuthController"/> over the framework's
/// <see cref="AuthControllerBase"/>, routed at <c>Auth</c>, with exactly the actions a visitor with no
/// token needs open (register, sign in, refresh, and the framework's own end-session action) and every
/// other action requiring a signed-in caller. Read the way ASP.NET Core composes endpoint metadata:
/// the controller's attributes plus the most derived action's, inherited ones included, so an
/// <c>[AllowAnonymous]</c> anywhere in that set opens the action.
/// </summary>
public sealed class SignInSurfaceTests
{
    [Fact]
    public void AuthController_DerivesFromTheFrameworkBase() =>
        typeof(AuthController).Should().BeDerivedFrom<AuthControllerBase>();

    [Fact]
    public void AuthController_IsRoutedAtAuth()
    {
        var route = typeof(AuthController).GetCustomAttribute<RouteAttribute>(inherit: false);

        route.Should().NotBeNull("the derived controller supplies the route");
        route.Template.Should().Be("Auth");
    }

    [Fact]
    public void AuthController_RequiresASignedInCallerAsAType() =>
        typeof(AuthController).IsDefined(typeof(AuthorizeAttribute), inherit: false)
            .Should().BeTrue("every action not explicitly made anonymous below then requires a token");

    [Fact]
    public void AuthController_IsNotAnonymousAsAType() =>
        typeof(AuthController).IsDefined(typeof(AllowAnonymousAttribute), inherit: true)
            .Should().BeFalse("a type-level [AllowAnonymous] would open the session list and the revoke actions too");

    [Fact]
    public void AnonymousActions_AreExactlyRegisterSignInRefreshAndEndSession()
    {
        var anonymous = Endpoints(typeof(AuthController))
            .Where(endpoint => endpoint.IsAnonymous)
            .Select(endpoint => endpoint.Action.Name)
            .Distinct(StringComparer.Ordinal)
            .Order(StringComparer.Ordinal)
            .ToList();

        anonymous.Should().Equal(
            ["EndSessionAsync", "LoginAsync", "RefreshAsync", "RegisterAsync"],
            "a visitor needs these four to get a token or drop one; everything else names the caller's own account");
    }

    [Fact]
    public void EveryOtherAction_RequiresASignedInCaller()
    {
        var endpoints = Endpoints(typeof(AuthController));
        endpoints.Should().Contain(endpoint => !endpoint.IsAnonymous, "the controller keeps the signed-in actions of the base (sessions, revoke)");

        endpoints.Where(endpoint => !endpoint.IsAnonymous)
            .Should().OnlyContain(endpoint => endpoint.Metadata.OfType<IAuthorizeData>().Any(), "a non-anonymous action carries an authorization requirement");
    }

    [Fact]
    public void SignInActions_AreDeclaredOnTheIdentityController_SoTheAllowListSeesThem()
    {
        // The anonymous-endpoint gate reads attributes DeclaredOnly. Re-declaring the three overrides
        // on the derived controller is what puts them in front of the reviewed allow-list.
        string[] overrides = ["RegisterAsync", "LoginAsync", "RefreshAsync"];
        var declared = typeof(AuthController)
            .GetMethods(BindingFlags.Public | BindingFlags.Instance | BindingFlags.DeclaredOnly)
            .Where(method => method.IsDefined(typeof(AllowAnonymousAttribute), inherit: false))
            .Select(method => method.Name)
            .ToList();

        declared.Should().BeEquivalentTo(overrides);
    }

    private static List<Endpoint> Endpoints(Type controller) =>
    [
        .. controller.GetMethods(BindingFlags.Public | BindingFlags.Instance)
            .Where(method => !method.IsDefined(typeof(NonActionAttribute), inherit: true)
                && method.GetCustomAttributes(inherit: true).OfType<HttpMethodAttribute>().Any())
            .Select(method => new Endpoint(controller, method)),
    ];

    private sealed record Endpoint(Type Controller, MethodInfo Action)
    {
        public IReadOnlyList<object> Metadata =>
            [.. Controller.GetCustomAttributes(inherit: true), .. Action.GetCustomAttributes(inherit: true)];

        public bool IsAnonymous => Metadata.OfType<IAllowAnonymous>().Any();
    }
}
