using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.Application.Auth;
using MMCA.Common.Application.Modules;
using MMCA.Common.Application.Settings;
using MMCA.Helpdesk.Identity.API;
using MMCA.Helpdesk.Identity.Application.Users.Authentication;

namespace MMCA.Helpdesk.Architecture.Tests.Identity;

/// <summary>
/// The Identity module's <c>ModuleLoader</c> contract (shared <see cref="ModuleConformanceTestsBase{TModule}"/>)
/// plus what its <c>Register</c> puts in the container: the sign-in service as the framework's
/// <see cref="IAuthenticationService"/>. A leaf module: it depends on no other module (the cross-module reference gate, now reading
/// Identity through the map, keeps every module off every other).
/// </summary>
public sealed class IdentityModuleTests : ModuleConformanceTestsBase<IdentityModule>
{
    protected override string ExpectedName => "Identity";

    [Fact]
    public void Register_MakesTheIdentityServiceTheAuthenticationService()
    {
        var services = new ServiceCollection();
        new IdentityModule().Register(services, new ConfigurationBuilder(), new ApplicationSettings());

        services.Where(descriptor => descriptor.ServiceType == typeof(IAuthenticationService))
            .Should().ContainSingle("exactly one sign-in service answers the Auth controller")
            .Which.ImplementationType.Should().Be<IdentityAuthenticationService>();
    }

    [Fact]
    public void Module_SeedsThroughAModuleSeeder()
    {
        // The first administrator is created at start-up through the framework's seeding contract.
        Type[] identityTypes =
        [
            .. typeof(IdentityModule).Assembly.GetTypes(),
            .. typeof(MMCA.Helpdesk.Identity.Infrastructure.Persistence.Seeding.FirstAdministratorSeeder).Assembly.GetTypes(),
        ];

        identityTypes.Should().Contain(
            type => type.IsClass && !type.IsAbstract && typeof(IModuleSeeder).IsAssignableFrom(type),
            "without a module seeder ModuleLoader never runs FirstAdministratorSeeder");
    }
}
