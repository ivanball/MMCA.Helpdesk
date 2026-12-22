using Microsoft.AspNetCore.Mvc.Testing;
using MMCA.Common.Testing.Fixtures;

namespace MMCA.Helpdesk.Integration.Tests.Infrastructure;

/// <summary>
/// Boots the real API host in-process against a throwaway SQL Server database, through the
/// framework's <see cref="SqlServerIntegrationTestFixtureBase{TEntryPoint}"/>: LocalDB by default, the
/// server named by <c>HELPDESK_TEST_SQL_BASE</c> when it is set (CI points it at a SQL Server service
/// container); the host's <c>DatabaseInitStrategy=Migrate</c> applies the migrations on first start,
/// the data is reset before each test and the database is dropped on disposal.
/// <para>
/// The host's settings give the second sample tenant a database of its own. Here that override is
/// pointed at the SAME throwaway database as everything else, so both tenants share one set of tables
/// and the only thing separating their rows is the framework's tenant filter and save interceptor.
/// That is the point: a test over two databases would pass with the filter switched off.
/// </para>
/// </summary>
public sealed class HelpdeskIntegrationTestFixture : SqlServerIntegrationTestFixtureBase<Program>
{
    /// <summary>The first sample tenant, which shares the pooled database in the host's settings.</summary>
    public const string FirstTenant = "acme";

    /// <summary>The second sample tenant, whose database-per-tenant override is re-pointed here.</summary>
    public const string SecondTenant = "globex";

    /// <inheritdoc />
    protected override string SqlBaseEnvironmentVariable => "HELPDESK_TEST_SQL_BASE";

    /// <inheritdoc />
    protected override string DatabaseNamePrefix => "Helpdesk_IntegrationTest";

    /// <summary>
    /// Each <c>DataSources</c> entry the host declares gets a throwaway database of its own. This host
    /// declares none, so nothing changes here; an application scaffolded from this repository gains one
    /// entry per module, and its integration tier then runs each module against its own database, as
    /// it does when deployed.
    /// </summary>
    protected override bool UseDatabasePerDataSource => true;

    /// <inheritdoc />
    protected override WebApplicationFactory<Program> CreateFactory() => new();

    /// <inheritdoc />
    protected override void ConfigureTestEnvironment(Action<string, string?> setEnvironmentVariable)
    {
        ArgumentNullException.ThrowIfNull(setEnvironmentVariable);

        setEnvironmentVariable(
            $"Tenancy__Tenants__{SecondTenant}__DataSources__Default__SQLServerConnectionString",
            ConnectionString);
    }
}
