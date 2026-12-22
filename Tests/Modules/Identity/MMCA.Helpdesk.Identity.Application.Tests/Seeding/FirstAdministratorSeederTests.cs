using System.Security.Cryptography;
using AwesomeAssertions;
using Microsoft.Extensions.Logging;
using MMCA.Common.Infrastructure.Persistence.DbContexts.Seeding;
using MMCA.Helpdesk.Identity.Application.Tests.Support;
using MMCA.Helpdesk.Identity.Domain.Users;
using MMCA.Helpdesk.Identity.Infrastructure.Persistence.Seeding;

namespace MMCA.Helpdesk.Identity.Application.Tests.Seeding;

/// <summary>
/// The first administrator comes from settings plus a secret password (section <c>FirstAdministrator</c>:
/// template:begin tenancySwap
/// Email, Name, Password, Tenant). The seeder creates one Administrator in that tenant, only while no
/// ACTIVE administrator exists in that tenant; with no email or no password, or with a password the
/// template:end tenancySwap
/// framework's rules refuse, it creates nothing and logs why; and no log line ever holds the password.
/// template:begin tenancy
/// <para>
/// Each test starts in a scope with NO tenant resolved, as start-up seeding runs outside any request:
/// the seeder has to put itself in the settings' tenant, or the store refuses the insert (as the
/// framework's tenant save interceptor does) and reads nothing.
/// </para>
/// template:end tenancy
/// </summary>
public sealed class FirstAdministratorSeederTests : IDisposable
{
    private const string AdminEmail = "first.admin@example.test";
    private const string AdminName = "First Admin";

    private readonly IdentityApplicationHarness _harness = new();
    private readonly string _password = IdentityApplicationHarness.NewValidPassword();

    [Fact]
    public void Seeder_IsAFrameworkSeeder_ReadingTheFirstAdministratorSection()
    {
        typeof(FirstAdministratorSeeder).Should().BeDerivedFrom<DbSeeder>();
        FirstAdministratorSettings.SectionName.Should().Be("FirstAdministrator");
    }

    [Fact]
    // template:begin tenancySwap
    public async Task WithNoAdministrator_CreatesOneActiveAdministrator_InTheSettingsTenant()
    // template:end tenancySwap
    {
        _harness.FirstAdministrator = Settings(" First.Admin@Example.TEST ", _password);

        await SeedAsync();

        var admin = _harness.Database.Users.AllRows.Should().ContainSingle().Subject;
        admin.Role.Should().Be(UserRole.Administrator);
        admin.Status.Should().Be(UserLifecycle.Active);
        admin.Email.Value.Should().Be(AdminEmail);
        admin.Name.Should().Be(AdminName);
        // template:begin tenancy
        admin.TenantId.Should().Be(IdentityApplicationHarness.FirstTenant);
        // template:end tenancy
        _harness.Passwords.VerifyPassword(_password, admin.PasswordHash, admin.PasswordSalt)
            .Should().BeTrue("the administrator signs in with the password from the secret setting");
    }

    [Fact]
    public async Task WithOnlyAMember_StillCreatesTheAdministrator()
    {
        // template:begin tenancySwap
        _harness.SeedAccount("someone@example.test", UserRole.Member, IdentityApplicationHarness.FirstTenant);
        // template:end tenancySwap
        _harness.FirstAdministrator = Settings(AdminEmail, _password);

        await SeedAsync();

        _harness.Database.Users.AllRows.Should().ContainSingle(user => user.Role == UserRole.Administrator)
            .Which.Email.Value.Should().Be(AdminEmail);
    }

    [Fact]
    // template:begin tenancySwap
    public async Task WithAnActiveAdministratorInTheTenant_CreatesNothing()
    // template:end tenancySwap
    {
        // template:begin tenancySwap
        _harness.SeedAccount("existing.admin@example.test", UserRole.Administrator, IdentityApplicationHarness.FirstTenant);
        // template:end tenancySwap
        _harness.FirstAdministrator = Settings(AdminEmail, _password);

        await SeedAsync();

        // template:begin tenancySwap
        _harness.Database.Users.AllRows.Should().ContainSingle("an active administrator already exists in the tenant");
        // template:end tenancySwap
        _harness.Database.Saves.Should().Be(0);
    }

    [Fact]
    public async Task RunTwice_CreatesOneAdministrator()
    {
        _harness.FirstAdministrator = Settings(AdminEmail, _password);

        await SeedAsync();
        await SeedAsync();

        _harness.Database.Users.AllRows.Should().ContainSingle(user => user.Role == UserRole.Administrator, "every start runs the seeder");
    }

    // template:begin tenancy
    [Fact]
    public async Task WithAnAdministratorOnlyInAnotherTenant_StillCreatesOneInTheSettingsTenant()
    {
        _harness.SeedAccount("other.admin@example.test", UserRole.Administrator, IdentityApplicationHarness.SecondTenant);
        _harness.FirstAdministrator = Settings(AdminEmail, _password);

        await SeedAsync();

        _harness.Database.Users.AllRows
            .Where(user => user.Role == UserRole.Administrator && user.TenantId == IdentityApplicationHarness.FirstTenant)
            .Should().ContainSingle("another tenant's administrator does not administer this one")
            .Which.Email.Value.Should().Be(AdminEmail);
    }

    // template:end tenancy
    [Fact]
    public async Task WithOnlyADeactivatedAdministrator_CreatesAnActiveOne()
    {
        // template:begin tenancySwap
        var former = _harness.SeedAccount("former.admin@example.test", UserRole.Administrator, IdentityApplicationHarness.FirstTenant);
        // template:end tenancySwap
        former.Deactivate().IsSuccess.Should().BeTrue();
        _harness.FirstAdministrator = Settings(AdminEmail, _password);

        await SeedAsync();

        _harness.Database.Users.AllRows
            .Should().ContainSingle(user => user.Role == UserRole.Administrator && user.Status == UserLifecycle.Active)
            .Which.Email.Value.Should().Be(AdminEmail);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    public async Task WithNoEmail_CreatesNothing_AndLogsIt(string? email)
    {
        _harness.FirstAdministrator = Settings(email, _password);

        await SeedAsync();

        _harness.Database.Users.AllRows.Should().BeEmpty();
        SeederLog().Should().NotBeEmpty("an operator must be able to see why no administrator was created");
        AssertPasswordNeverLogged();
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    public async Task WithNoPassword_CreatesNothing_AndLogsIt(string? password)
    {
        _harness.FirstAdministrator = Settings(AdminEmail, password);

        await SeedAsync();

        _harness.Database.Users.AllRows.Should().BeEmpty("an administrator with no password could never sign in");
        SeederLog().Should().NotBeEmpty("an operator must be able to see why no administrator was created");
    }

    [Fact]
    public async Task WithAPasswordTheRulesRefuse_CreatesNothing_AndLogsTheCodes()
    {
        // Three lower-case letters: too short, and no upper-case letter, digit or special character.
        var weak = new string('x', 3);
        _harness.FirstAdministrator = Settings(AdminEmail, weak);

        await SeedAsync();

        _harness.Database.Users.AllRows.Should().BeEmpty();
        var logged = string.Join(Environment.NewLine, SeederLog().Select(entry => entry.AllText));
        logged.Should().Contain("MinLength").And.Contain("Digit").And.Contain("Uppercase",
            "the log names each framework password rule the setting breaks, so the operator can fix it");
    }

    [Fact]
    public async Task WithAPasswordTheRulesRefuse_NeverLogsThePassword()
    {
        // Long enough to be unmistakable in a log line, but with no digit and no special character.
        var weak = "Onlyletters" + string.Concat(RandomNumberGenerator.GetBytes(16).Select(b => (char)('a' + b % 26)));
        _harness.FirstAdministrator = Settings(AdminEmail, weak);

        await SeedAsync();

        _harness.Database.Users.AllRows.Should().BeEmpty();
        SeederLog().Should().NotBeEmpty();
        _harness.Logs.Entries.Should().NotContain(entry => entry.AllText.Contains(weak, StringComparison.Ordinal),
            "a refused password is still somebody's password");
    }

    [Fact]
    public async Task WhenItCreatesTheAdministrator_NeverLogsThePassword()
    {
        _harness.FirstAdministrator = Settings(AdminEmail, _password);

        await SeedAsync();

        _harness.Database.Users.AllRows.Should().ContainSingle();
        AssertPasswordNeverLogged();
    }

    public void Dispose() => _harness.Dispose();

    private static FirstAdministratorSettings Settings(string? email, string? password) => new()
    {
        Email = email!,
        Name = AdminName,
        Password = password!,
        // template:begin tenancy
        Tenant = IdentityApplicationHarness.FirstTenant,
        // template:end tenancy
    };

    // template:begin tenancySwap
    private Task SeedAsync()
    {
        // A fresh start-up scope: no request, so no tenant resolved.
        _harness.Tenant.StartNewScope(null);
        return _harness.Create<FirstAdministratorSeeder>().SeedAsync(TestContext.Current.CancellationToken);
    }

    // template:end tenancySwap
    private List<LogEntry> SeederLog() =>
        [.. _harness.Logs.Entries.Where(entry => entry.Category.Contains(nameof(FirstAdministratorSeeder), StringComparison.Ordinal) && entry.Level >= LogLevel.Information)];

    private void AssertPasswordNeverLogged() =>
        _harness.Logs.Entries.Should().NotContain(entry => entry.AllText.Contains(_password, StringComparison.Ordinal),
            "the password is a secret and never reaches a log line");
}
