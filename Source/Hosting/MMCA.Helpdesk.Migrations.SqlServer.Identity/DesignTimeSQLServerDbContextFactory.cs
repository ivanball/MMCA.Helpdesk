using Microsoft.EntityFrameworkCore.Design;
using MMCA.Common.Infrastructure.Persistence.DataSources;
using MMCA.Common.Infrastructure.Persistence.DbContexts;
using MMCA.Common.Infrastructure.Persistence.DbContexts.Design;

namespace MMCA.Helpdesk.Migrations.SqlServer.Identity;

/// <summary>
/// Design-time factory for the Identity database. Used by <c>dotnet ef migrations</c>; builds a
/// per-source context over the single Common <see cref="SQLServerDbContext"/> and discovers the
/// module's EF configurations from its Infrastructure assembly. The connection string is only used
/// by <c>migrations apply</c>/<c>database update</c>; <c>migrations add</c>/<c>script</c> never connect.
/// </summary>
/// <remarks>
/// This declares the <c>Identity</c> data source plus a PLACEHOLDER top-level connection whose identity
/// matches no real database. The Identity database is never the solution's <c>Default</c> source (the
/// first module keeps that role). The placeholder matters because the resolver seeds <c>Default</c>
/// from a factory's single named entry when no top-level connection exists, which would scaffold the
/// Default-source-only framework tables (<c>ScheduledJobs</c>, the webhook subscriptions) into these
/// migrations. They are not in the running model of this database, and EF refuses to migrate a
/// database whose model has pending changes. The placeholder is never used to connect. Point
/// <c>HELPDESK_IDENTITY_SQL</c> at a real database to apply.
/// </remarks>
public sealed class DesignTimeSQLServerDbContextFactory : IDesignTimeDbContextFactory<SQLServerDbContext>
{
    public SQLServerDbContext CreateDbContext(string[] args) =>
        DesignTimeDbContextHelper.CreateSqlServer(args, options =>
        {
            var connectionString = Environment.GetEnvironmentVariable("HELPDESK_IDENTITY_SQL")
                ?? "Server=localhost;Database=Helpdesk_Identity;Trusted_Connection=True;TrustServerCertificate=True;MultipleActiveResultSets=True";

            options.DataSourceName = "Identity";

            // A deliberately unmatchable placeholder: with NO top-level connection the resolver seeds
            // Default from this factory's single named entry. Never used to connect.
            options.ConnectionStrings = new ConnectionStringSettings { SQLServerConnectionString = "Server=localhost;Database=__AppDefaultPlaceholder" };
            options.DataSources["Identity"] = new DataSourceEntrySettings
            {
                SQLServerConnectionString = connectionString,
                SQLServerMigrationsAssembly = typeof(DesignTimeSQLServerDbContextFactory).Assembly.GetName().Name!,
            };

            // Framework tables that only exist when the host opts in. Keep these in step with the host's
            // AuditTrail:Enabled / Scheduler:Enabled, or the scaffolded model drifts from the running one.
            // template:begin tenancy
            // Tenancy needs no flag here: the TenantId column follows from ITenantEntity on the account.
            // template:end tenancy
            // No EnableWebhooks: the webhook subscription table lives in the Default source only.
            options.EnableAuditTrail = true;
            options.EnableScheduler = true;

            // The refresh sessions live with the accounts that own them (RefreshSessions:Enabled and
            // RefreshSessions:DataSourceName = Identity in the host's settings).
            options.EnableRefreshSessions = true;
            options.AddConfigurationAssembly(typeof(MMCA.Helpdesk.Identity.Infrastructure.AssemblyReference).Assembly);
        });
}
