using Microsoft.Extensions.Options;
using MMCA.Common.UI.Web.SameOriginProxy;

namespace MMCA.Helpdesk.UI.Web.Hosting;

/// <summary>
/// Keeps the framework's same-origin API proxy from forwarding anything. The protected session handoff
/// this host needs comes only with <c>MapCommonSameOriginApiProxy</c>, which also maps
/// <c>{PathPrefix}/{**path}</c> (by default <c>/api/**</c>) and forwards it to the API with the caller's
/// template:begin tenancySwap
/// headers. The API trusts the <c>X-Tenant-Id</c> header because this host's server-side clients are its
/// one caller, so on this host's public address the prefix would let anyone name a tenant. Every page
/// template:end tenancySwap
/// calls the API server-side, so nothing is served under the prefix: any method, signed in or not,
/// whatever the headers, is answered 404 and the API is never called.
/// </summary>
/// <remarks>
/// The prefix is read from <see cref="SameOriginApiProxySettings.PathPrefix"/>, so a moved prefix stays
/// refused. It is matched on whole segments, ignoring case, as routing matches it.
/// </remarks>
internal static class ApiPrefixRefusal
{
    /// <summary>Answers every request under the proxy's path prefix with 404 before anything else handles it.</summary>
    /// <param name="app">The host's request pipeline.</param>
    /// <returns>The same pipeline.</returns>
    internal static IApplicationBuilder UseApiPrefixRefusal(this IApplicationBuilder app)
    {
        ArgumentNullException.ThrowIfNull(app);

        var prefix = new PathString(app.ApplicationServices.GetRequiredService<IOptions<SameOriginApiProxySettings>>().Value.PathPrefix);
        return app.Use((context, next) =>
        {
            if (context.Request.Path.StartsWithSegments(prefix, StringComparison.OrdinalIgnoreCase))
            {
                context.Response.StatusCode = StatusCodes.Status404NotFound;
                return Task.CompletedTask;
            }

            return next(context);
        });
    }
}
