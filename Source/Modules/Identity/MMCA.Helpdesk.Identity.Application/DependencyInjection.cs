using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using MMCA.Common.Application.Auth;
using MMCA.Helpdesk.Identity.Application.Users.Authentication;

namespace MMCA.Helpdesk.Identity.Application;

/// <summary>
/// Registers the Identity module application layer: the sign-in service the framework's Auth
/// controller answers through, and the framework's validator bundle it takes. The module declares no
/// command or query of its own, so there is nothing to scan.
/// </summary>
public static class DependencyInjection
{
    extension(IServiceCollection services)
    {
        public IServiceCollection AddModuleIdentityApplication()
        {
            // The login, register and refresh validators, bundled the way AuthenticationServiceBase takes them.
            services.TryAddScoped<AuthenticationValidators>();
            services.TryAddScoped<IAuthenticationService, IdentityAuthenticationService>();

            return services;
        }
    }
}
