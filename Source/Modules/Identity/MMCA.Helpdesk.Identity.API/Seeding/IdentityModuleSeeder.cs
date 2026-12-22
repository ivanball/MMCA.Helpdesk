using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.Application.Modules;
using MMCA.Helpdesk.Identity.Infrastructure.Persistence.Seeding;

namespace MMCA.Helpdesk.Identity.API.Seeding;

/// <summary>
/// Runs the module's start-up seeding after the migrations (the framework calls every module seeder of
/// an enabled module): the first administrator of a new deployment, created from the
/// template:begin tenancySwap
/// <c>FirstAdministrator</c> settings when the configured tenant has no active administrator. It runs
/// on every start, in a scope of its own, and does nothing once that tenant has one.
/// template:end tenancySwap
/// </summary>
public sealed class IdentityModuleSeeder : IModuleSeeder
{
    /// <inheritdoc />
    public string ModuleName => IdentityModule.ModuleName;

    /// <inheritdoc />
    public async Task SeedAsync(IServiceProvider serviceProvider, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(serviceProvider);
        await using var scope = serviceProvider.CreateAsyncScope();
        var seeder = scope.ServiceProvider.GetRequiredService<FirstAdministratorSeeder>();
        await seeder.SeedAsync(cancellationToken).ConfigureAwait(false);
    }
}
