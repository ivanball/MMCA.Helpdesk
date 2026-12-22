using Microsoft.EntityFrameworkCore.Metadata;
using MMCA.Common.Infrastructure.Persistence.DataSources;
using MMCA.Common.Infrastructure.Persistence.DbContexts.Design;
using MMCA.Helpdesk.Identity.Domain.Users;

namespace MMCA.Helpdesk.Architecture.Tests.Identity;

/// <summary>
/// template:begin tenancySwap
/// The account table's email index (<c>UserConfiguration</c>): an email is unique WITHIN a tenant, not
/// across tenants, so the same address can hold one account in each tenant. The model is built the way
/// template:end tenancySwap
/// <c>dotnet ef</c> builds it, through <see cref="DesignTimeDbContextHelper"/>, for the Identity data
/// source; no connection is ever made.
/// </summary>
public sealed class UserEmailIndexTests
{
    /// <summary>A placeholder: the model is built offline, so no connection is ever made.</summary>
    private const string DesignTimeConnection = "unused";

    private readonly IEntityType _users = BuildModel().FindEntityType(typeof(User))
        ?? throw new InvalidOperationException("The Identity data source maps no User table.");

    // template:begin tenancy
    [Fact]
    public void Email_IsUniqueWithinATenant() =>
        _users.GetIndexes()
            .Should().Contain(
                index => index.IsUnique
                    && index.Properties.Count == 2
                    && index.Properties.Any(property => property.Name == nameof(User.Email))
                    && index.Properties.Any(property => property.Name == nameof(User.TenantId)),
                "two accounts of one tenant may not share an email");

    [Fact]
    public void Email_IsNotUniqueAcrossTenants() =>
        _users.GetIndexes()
            .Should().NotContain(
                index => index.IsUnique && index.Properties.Count == 1 && index.Properties[0].Name == nameof(User.Email),
                "a unique index on the email alone would refuse the same address in a second tenant");

    // template:end tenancy
    [Fact]
    public void Users_LiveInTheIdentityDataSource() =>
        _users.Should().NotBeNull("the configuration assembly maps the account table when the Identity data source is built");

    private static IModel BuildModel()
    {
        using var context = DesignTimeDbContextHelper.CreateSqlServer([], options =>
        {
            options.DataSourceName = "Identity";
            options.ConnectionStrings = new ConnectionStringSettings { SQLServerConnectionString = DesignTimeConnection };
            options.DataSources["Identity"] = new DataSourceEntrySettings { SQLServerConnectionString = DesignTimeConnection };
            options.AddConfigurationAssembly(typeof(MMCA.Helpdesk.Identity.Infrastructure.Persistence.Seeding.FirstAdministratorSeeder).Assembly);
        });

        return context.Model;
    }
}
