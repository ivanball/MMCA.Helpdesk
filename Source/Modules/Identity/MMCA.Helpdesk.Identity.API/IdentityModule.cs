using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.Application.Modules;
using MMCA.Common.Application.Settings;

namespace MMCA.Helpdesk.Identity.API;

/// <summary>
/// Identity module entry point discovered and registered by the framework's <c>ModuleLoader</c>: the
/// sign-in accounts, the sign-in service behind <c>AuthController</c>, and the first administrator.
/// A leaf module: no dependencies, so it relies on the default <c>Dependencies</c> and
/// <c>RequiresDependencies</c> from <see cref="IModule"/>.
/// </summary>
public sealed class IdentityModule : IModule
{
    /// <summary>The module's name, as the <c>Modules</c> settings and the module seeder name it.</summary>
    public const string ModuleName = "Identity";

    public string Name => ModuleName;

    public void Register(IServiceCollection services, IConfigurationBuilder configuration, ApplicationSettings applicationSettings) =>
        services.AddIdentityModule();
}
