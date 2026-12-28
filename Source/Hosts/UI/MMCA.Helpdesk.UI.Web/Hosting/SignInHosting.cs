using Microsoft.AspNetCore.Components.Authorization;
using Microsoft.Extensions.DependencyInjection.Extensions;
using MMCA.Common.API;
using MMCA.Common.API.SessionCookies;
using MMCA.Common.UI;
using MMCA.Common.UI.Services.Auth;
using MMCA.Common.UI.Services.Auth.Tokens;
using MMCA.Common.UI.Services.Preferences;
using MMCA.Common.UI.Web;
using MMCA.Common.UI.Web.SameOriginProxy;

namespace MMCA.Helpdesk.UI.Web.Hosting;

/// <summary>
/// Sign-in for this host: the framework's cookie session, wired the way <c>AddMmcaBlazorWebHost</c>
/// wires it, in three calls from <c>Program.cs</c> (services, middleware, endpoints).
/// </summary>
internal static class SignInHosting
{
    /// <summary>
    /// Registers the sign-in services.
    /// <list type="bullet">
    ///   <item><c>AddUIShared</c>: the framework's sign-in and register services (<c>IAuthUIService</c>,
    ///   <c>SignOutNavigator</c>) and the "APIClient" they call the API through, which carries the bearer
    ///   (<c>AuthDelegatingHandler</c>). It reads <c>Api:ApiEndpoint</c>, copied from
    ///   <c>Api:BaseAddress</c> before this runs.</item>
    ///   <item><c>AddServerAuthSessionCookie</c>: the HttpOnly session cookies. A page request reads the
    ///   access token from the cookie, refreshing it through the API when it has run out.</item>
    ///   <item><c>AddSessionCookieAuthentication</c>: the request's user is the one in that cookie, so the
    ///   server render and the endpoint authorization of an <c>[Authorize]</c> page see the signed-in
    ///   person; a visitor is challenged to <c>/login</c>.</item>
    ///   <item><c>AddCommonServerTokenStorage</c> and <c>JwtAuthenticationStateProvider</c>: the circuit's
    ///   token store over the same cookie, and the authentication state the pages and the layout read.</item>
    ///   <item><c>AddCommonSameOriginApiProxy</c>: the protected handoff that writes those cookies. A
    ///   sign-in on the circuit happens server to server, so the token pair exists only in the circuit;
    ///   the framework's <c>mmca-auth-cookie.js</c> (loaded by <c>App.razor</c>) posts an opaque value to
    ///   <c>/auth/session-cookie/handoff</c>, and that answer sets the cookies. It replaces the cookie sync
    ///   and the token refresher registered before it, so it comes after both. Its <c>/api/**</c>
    ///   forwarding is off (<c>SameOriginApiProxy:ForwardApiRequests</c> in <c>appsettings.json</c>):
    ///   the path answers 404 and the API is never called.
    ///   template:begin tenancy
    ///   Keep it off: the API trusts the <c>X-Tenant-Id</c> header because this host's server-side
    ///   clients are its one caller, and a forwarded request would let anyone name a tenant.
    ///   template:end tenancy
    ///   </item>
    /// </list>
    /// template:begin tenancySwap
    /// The API resolves the tenant from the <c>X-Tenant-Id</c> header this host sets, on sign-in and on
    /// every refresh too, so the framework's two clients carry it like the typed API client, and the
    /// visitor's address (<c>AddBrowserOriginForwarding</c>) so the API meters each visitor on its own.
    /// The framework binds <c>BrowserHostTenants</c> on the first of these calls only, so chaining the
    /// handler onto several clients lists each host once.
    /// template:end tenancySwap
    /// </summary>
    /// <param name="services">The host's services.</param>
    /// <param name="configuration">The host's configuration.</param>
    /// <param name="apiBaseAddress">The API's address.</param>
    /// <returns>The same services.</returns>
    internal static IServiceCollection AddSignIn(this IServiceCollection services, IConfiguration configuration, string apiBaseAddress)
    {
        services.AddUIShared(configuration);

        // Theme and language stay in the browser: the API has no endpoint that stores them.
        services.RemoveAll<IUserPreferenceWriter>();
        services.Replace(ServiceDescriptor.Scoped<IUserPreferenceReader, BrowserOnlyPreferenceReader>());

        services.AddHttpClient("APIClient")
            // template:begin tenancySwap
            .AddBrowserOriginForwarding()
            .AddTenantFromBrowserHost(configuration);
        // template:end tenancySwap
        services.AddServerAuthSessionCookie(apiBaseAddress);

        // The refresh client's name is the framework's CookieSessionRefresher.RefreshClientName, which is internal.
        services.AddHttpClient("SessionCookieRefreshClient")
            // template:begin tenancySwap
            .AddBrowserOriginForwarding()
            .AddTenantFromBrowserHost(configuration);
        // template:end tenancySwap
        services.AddClientAuthSessionCookieSync();
        services.AddAuthentication(SessionCookieAuthenticationHandler.SchemeName)
            .AddSessionCookieAuthentication();
        services.AddAuthorization();
        services.AddCommonServerTokenStorage();
        services.AddScoped<ITokenRefresher, SameOriginProxyTokenRefresher>();
        services.AddCommonSameOriginApiProxy(configuration);
        services.AddScoped<AuthenticationStateProvider, JwtAuthenticationStateProvider>();
        services.AddCascadingAuthenticationState();

        return services;
    }

    /// <summary>
    /// The session middleware: refresh an expired access cookie through the API first, then read the
    /// person from it, then hold each <c>[Authorize]</c> page to it. Runs before antiforgery, since its
    /// token is bound to the signed-in user.
    /// </summary>
    /// <param name="app">The host's request pipeline.</param>
    /// <returns>The same pipeline.</returns>
    internal static IApplicationBuilder UseSignIn(this IApplicationBuilder app)
    {
        app.UseCookieSessionRefresh();
        app.UseAuthentication();
        app.UseAuthorization();

        return app;
    }

    /// <summary>
    /// The session endpoints on this host's own origin: the sign-out's cookie delete
    /// (<c>DELETE /auth/session-cookie</c>, which also ends the refresh session at the API, best effort),
    /// the claims-only session read, and the protected handoffs (<c>POST /auth/session-cookie/handoff</c>
    /// sets the session cookies after a sign-in on the circuit, <c>POST /auth/session/handoff</c> gives the
    /// circuit its token from them), plus the proxy's <c>/api/**</c> route, which answers 404 here.
    /// </summary>
    /// <param name="endpoints">The host's endpoints.</param>
    /// <returns>The same endpoints.</returns>
    internal static IEndpointRouteBuilder MapSignIn(this IEndpointRouteBuilder endpoints)
    {
        endpoints.MapSessionCookieEndpoints();
        endpoints.MapCommonSameOriginApiProxy();

        return endpoints;
    }
}
