using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using MMCA.Helpdesk.Identity.Infrastructure.Persistence.Seeding;

namespace MMCA.Helpdesk.Identity.Infrastructure;

/// <summary>
/// Registers the Identity module infrastructure layer: the first-administrator seeder and its
/// settings. The call is also load-bearing on its own: the framework discovers EF entity
/// configurations by scanning the assemblies ALREADY LOADED into the process, and this call is the
/// code that makes the host load this assembly.
/// </summary>
public static class DependencyInjection
{
    extension(IServiceCollection services)
    {
        public IServiceCollection AddModuleIdentityInfrastructure()
        {
            services.AddOptions<FirstAdministratorSettings>()
                .BindConfiguration(FirstAdministratorSettings.SectionName);
            services.TryAddScoped<FirstAdministratorSeeder>();

            return services;
        }
    }
}
