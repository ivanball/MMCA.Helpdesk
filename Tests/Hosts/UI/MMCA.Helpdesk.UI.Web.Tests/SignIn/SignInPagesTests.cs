using System.Net;
using System.Reflection;
using AwesomeAssertions;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Mvc.Testing;
using MMCA.Helpdesk.UI.Web.Tests.Hosting;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.SignIn;

/// <summary>
/// The pages of the UI host and who may open them: <c>/login</c> and <c>/register</c> are route
/// wrappers over the framework's sign-in and register pages, open to a visitor; every other routable
/// page of the host requires a signed-in person, and the router enforces that on interactive
/// navigation too (an <c>[Authorize]</c> page under a plain <c>RouteView</c> renders for anyone).
/// </summary>
public sealed class SignInPagesTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    private static readonly string[] OpenRoutes = ["/login", "/register"];

    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    [Theory]
    [InlineData("/login")]
    [InlineData("/register")]
    public void SignInRoute_IsAPageOfTheHost_OpenToAVisitor(string route)
    {
        var page = RoutablePages().Where(type => Routes(type).Contains(route, StringComparer.OrdinalIgnoreCase)).ToList();

        page.Should().ContainSingle("{0} is routed by one wrapper page of the UI host", route);
        IsOpen(page[0]).Should().BeTrue("a visitor must reach {0} to get a session at all", route);
    }

    [Theory]
    [InlineData("/login")]
    [InlineData("/register")]
    public async Task SignInRoute_AnswersAVisitor(string route)
    {
        using var browser = Browser();

        using var response = await browser.GetAsync(new Uri(route, UriKind.Relative), Cancel);

        response.StatusCode.Should().Be(HttpStatusCode.OK, "a visitor opens {0} without signing in", route);
    }

    [Fact]
    public async Task SignInPage_OffersNoPasswordReset()
    {
        using var browser = Browser();

        var html = await browser.GetStringAsync(new Uri("/login", UriKind.Relative), Cancel);

        html.Should().Contain("type=\"password\"", "the answer must hold the rendered form, or the next check proves nothing");
        html.Should().NotContain("/forgot-password", "the app has no password recovery, so the link would lead to a page that cannot help");
    }

    [Fact]
    public void EveryOtherPage_RequiresASignedInPerson()
    {
        var pages = RoutablePages().Where(type => !Routes(type).Intersect(OpenRoutes, StringComparer.OrdinalIgnoreCase).Any()).ToList();
        // template:begin status
        pages.Should().HaveCountGreaterThanOrEqualTo(5, "the scan must read the host's own pages (list, detail, edit, history, status change)");

        // template:end status
        pages.Where(type => IsOpen(type) || !type.GetCustomAttributes(inherit: true).OfType<IAuthorizeData>().Any())
            .Select(type => type.FullName)
            // template:begin tenancySwap
            .Should().BeEmpty("every page of the host shows a tenant's data, so each one declares [Authorize]");
        // template:end tenancySwap
    }

    public static TheoryData<string> ClosedRoutes() =>
        [.. RoutablePages().SelectMany(Routes).Where(route => !route.Contains('{', StringComparison.Ordinal) && !OpenRoutes.Contains(route, StringComparer.OrdinalIgnoreCase)).Distinct(StringComparer.OrdinalIgnoreCase).Order(StringComparer.Ordinal)];

    [Theory]
    [MemberData(nameof(ClosedRoutes))]
    public async Task APage_RequestedByAVisitor_IsNotServed(string route)
    {
        using var browser = Browser();

        using var response = await browser.GetAsync(new Uri(route, UriKind.Relative), Cancel);

        response.StatusCode.Should().NotBe(HttpStatusCode.OK, "a visitor is sent to sign in, not shown {0}", route);
        if (response.StatusCode is HttpStatusCode.Redirect or HttpStatusCode.Found or HttpStatusCode.SeeOther or HttpStatusCode.TemporaryRedirect)
        {
            response.Headers.Location!.ToString().Should().Contain("/login", "a redirected visitor lands on the sign-in page");
        }
    }

    [Fact]
    public void Router_EnforcesPageAuthorization()
    {
        var routes = File.ReadAllText(Path.Combine(HostDirectory(), "Components", "Routes.razor"));

        routes.Should().Contain("AuthorizeRouteView", "a plain RouteView renders an [Authorize] page for anyone during interactive navigation");
        routes.Should().NotContain("<RouteView ", "the router renders every page through AuthorizeRouteView");
    }

    private HttpClient Browser() =>
        factory.CreateClient(new WebApplicationFactoryClientOptions
        {
            AllowAutoRedirect = false,
            // template:begin tenancySwap
            BaseAddress = new Uri("https://" + HelpdeskUiHostApplicationFactory.AcmeHost),
            // template:end tenancySwap
        });

    private static IEnumerable<Type> RoutablePages() =>
        typeof(MMCA.Helpdesk.UI.Web.Components.App).Assembly.GetTypes()
            .Where(type => type is { IsClass: true, IsAbstract: false } && typeof(IComponent).IsAssignableFrom(type) && Routes(type).Count > 0);

    private static List<string> Routes(Type type) =>
        [.. type.GetCustomAttributes<RouteAttribute>(inherit: false).Select(route => route.Template)];

    private static bool IsOpen(Type type) =>
        type.GetCustomAttributes(inherit: true).OfType<IAllowAnonymous>().Any();

    private static string HostDirectory()
    {
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory is not null && !File.Exists(Path.Combine(directory.FullName, "MMCA.Helpdesk.slnx")))
        {
            directory = directory.Parent;
        }

        directory.Should().NotBeNull("the tests run inside the repository");
        return Path.Combine(directory.FullName, "Source", "Hosts", "UI", "MMCA.Helpdesk.UI.Web");
    }
}
