// template:begin signIn
using System.Security.Cryptography;
// template:end signIn
using Microsoft.AspNetCore.Mvc.Testing;
using MMCA.Common.Testing.Fixtures;

namespace MMCA.Helpdesk.Integration.Tests.Infrastructure;

/// <summary>
/// Boots the real API host in-process against a throwaway SQL Server database, through the
/// framework's <see cref="SqlServerIntegrationTestFixtureBase{TEntryPoint}"/>: LocalDB by default, the
/// server named by <c>HELPDESK_TEST_SQL_BASE</c> when it is set (CI points it at a SQL Server service
/// container); the host's <c>DatabaseInitStrategy=Migrate</c> applies the migrations on first start,
/// the data is reset before each test and the database is dropped on disposal.
/// template:begin tenancy
/// <para>
/// The host's settings give the second sample tenant a database of its own. Here that override is
/// pointed at the SAME throwaway database as everything else, so both tenants share one set of tables
/// and the only thing separating their rows is the framework's tenant filter and save interceptor.
/// That is the point: a test over two databases would pass with the filter switched off.
/// </para>
/// template:end tenancy
/// </summary>
public sealed class HelpdeskIntegrationTestFixture : SqlServerIntegrationTestFixtureBase<Program>
{
    // template:begin tenancy
    /// <summary>The first sample tenant, which shares the pooled database in the host's settings.</summary>
    public const string FirstTenant = "acme";

    /// <summary>The second sample tenant, whose database-per-tenant override is re-pointed here.</summary>
    public const string SecondTenant = "globex";

    // template:end tenancy
    // template:begin signInTenancy
    /// <summary>The tenant the host seeds its first administrator in (FirstAdministrator:Tenant).</summary>
    public const string AdministratorTenant = FirstTenant;

    // template:end signInTenancy
    // template:begin signIn
    /// <summary>Gets the first administrator's email, handed to the host as a setting.</summary>
    public string AdministratorEmail { get; } = "first-admin-" + Guid.NewGuid().ToString("N") + "@example.test";

    /// <summary>Gets the first administrator's password: generated for this run, never a literal.</summary>
    public string AdministratorPassword { get; } = "Aa1!" + Convert.ToHexString(RandomNumberGenerator.GetBytes(12));

    // template:end signIn
    /// <inheritdoc />
    protected override string SqlBaseEnvironmentVariable => "HELPDESK_TEST_SQL_BASE";

    /// <inheritdoc />
    protected override string DatabaseNamePrefix => "Helpdesk_IntegrationTest";

    /// <summary>
    /// template:begin signInSwap
    /// Each <c>DataSources</c> entry the host declares gets a throwaway database of its own: the
    /// Identity module's accounts live in a database of their own here, as they do when deployed, and
    /// an application scaffolded from this repository gains one entry per further module.
    /// template:end signInSwap
    /// </summary>
    protected override bool UseDatabasePerDataSource => true;

    /// <inheritdoc />
    protected override WebApplicationFactory<Program> CreateFactory() => new();
    // template:begin signInOrTenancy

    /// <inheritdoc />
    protected override void ConfigureTestEnvironment(Action<string, string?> setEnvironmentVariable)
    {
        ArgumentNullException.ThrowIfNull(setEnvironmentVariable);

        // template:begin tenancy
        setEnvironmentVariable(
            $"Tenancy__Tenants__{SecondTenant}__DataSources__Default__SQLServerConnectionString",
            ConnectionString);

        // template:end tenancy
        // template:begin signIn
        // Sign-in: the host signs its tokens with HS256 from a key generated for this run, and seeds
        // its first administrator from settings whose password is generated for this run too.
        setEnvironmentVariable("Jwt__SigningAlgorithm", "HS256");
        setEnvironmentVariable("Jwt__SecretForKey", Convert.ToBase64String(RandomNumberGenerator.GetBytes(32)));
        setEnvironmentVariable("FirstAdministrator__Email", AdministratorEmail);
        setEnvironmentVariable("FirstAdministrator__Name", "First Administrator");
        setEnvironmentVariable("FirstAdministrator__Password", AdministratorPassword);
        // template:begin tenancy
        setEnvironmentVariable("FirstAdministrator__Tenant", AdministratorTenant);
        // template:end tenancy
        // template:end signIn
    }
    // template:end signInOrTenancy
}
