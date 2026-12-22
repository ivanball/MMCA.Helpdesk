using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using MMCA.Common.Application.Extensions;
// template:begin tenancy
using MMCA.Common.Application.Interfaces;
// template:end tenancy
using MMCA.Common.Application.Interfaces.Infrastructure.Auth;
using MMCA.Common.Application.Interfaces.Infrastructure.Persistence;
using MMCA.Common.Application.Validation;
using MMCA.Common.Infrastructure.Persistence.DbContexts.Seeding;
using MMCA.Helpdesk.Identity.Domain.Users;

namespace MMCA.Helpdesk.Identity.Infrastructure.Persistence.Seeding;

/// <summary>
/// template:begin tenancySwap
/// Creates the first <see cref="UserRole.Administrator"/> of the configured tenant from
/// <see cref="FirstAdministratorSettings"/>, only while that tenant has no ACTIVE administrator. It runs
/// on every start (through the module seeder) and does nothing once the tenant has one.
/// <para>
/// Start-up seeding runs outside any request, so no tenant is resolved: the seeder puts its scope in
/// the settings' tenant itself, which is what lets the framework's tenant filter read that tenant's
/// rows and its save interceptor stamp the new one. Once the tenant has an active administrator it
/// template:end tenancySwap
/// returns before it reads the email or the password, so a deployment that no longer passes the
/// password (its secret deleted after the first sign-in) starts quietly. Otherwise, with no email, no
/// password, or a password the framework's rules refuse, it creates nothing and logs why; the password
/// never reaches a log line (only the codes of the rules it breaks do).
/// </para>
/// </summary>
public sealed partial class FirstAdministratorSeeder(
    IUnitOfWork unitOfWork,
    // template:begin tenancy
    ITenantContext tenantContext,
    // template:end tenancy
    IPasswordHasher passwordHasher,
    IOptions<FirstAdministratorSettings> settings,
    ILogger<FirstAdministratorSeeder> logger) : DbSeeder
{
    private const string PasswordCodePrefix = "FirstAdministrator.Password";

    /// <inheritdoc />
    public override async Task SeedAsync(CancellationToken cancellationToken)
    {
        // template:begin tenancy
        if (string.IsNullOrWhiteSpace(settings.Value.Tenant))
        {
            NoTenant(logger);
            return;
        }

        var tenant = settings.Value.Tenant.Trim();
        if (!EnterTenant(tenant))
        {
            return;
        }

        // template:end tenancy
        var repository = unitOfWork.GetRepository<User, UserIdentifierType>();
        var role = UserRole.Administrator;
        var active = UserLifecycle.Active;
        if (await repository.ExistsAsync(user => user.Role == role && user.Status == active, cancellationToken: cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        var administrator = await AdministratorFromSettingsAsync(cancellationToken).ConfigureAwait(false);
        if (administrator is null)
        {
            return;
        }

        var email = administrator.Email;
        if (await repository.ExistsAsync(user => user.Email == email, cancellationToken: cancellationToken).ConfigureAwait(false))
        {
            // template:begin tenancySwap
            EmailTaken(logger, tenant);
            // template:end tenancySwap
            return;
        }

        var (hash, salt) = passwordHasher.HashPassword(settings.Value.Password);
        var password = administrator.ChangePassword(hash, salt);
        if (password.IsFailure)
        {
            InvalidAccount(logger, string.Join("; ", password.Errors.Select(error => error.Code)));
            return;
        }

        await repository.AddAsync(administrator, cancellationToken).ConfigureAwait(false);
        if (await SaveToleratingConcurrentSeedAsync(unitOfWork, cancellationToken).ConfigureAwait(false))
        {
            // template:begin tenancySwap
            Created(logger, tenant);
            // template:end tenancySwap
        }
    }

    /// <summary>
    /// Builds the administrator the settings describe, or logs why there is none: no email, no
    /// password, a password the framework's rules refuse (only the rule codes are logged), or an email
    /// or name the account refuses.
    /// </summary>
    private async Task<User?> AdministratorFromSettingsAsync(CancellationToken cancellationToken)
    {
        var configured = settings.Value;
        if (string.IsNullOrWhiteSpace(configured.Email))
        {
            NoEmail(logger);
            return null;
        }

        if (string.IsNullOrEmpty(configured.Password))
        {
            NoPassword(logger);
            return null;
        }

        var passwordCheck = await new StrongPasswordRules<FirstAdministratorSettings>(s => s.Password, codePrefix: PasswordCodePrefix)
            .ValidateAsync(configured, cancellationToken)
            .ConfigureAwait(false);
        if (!passwordCheck.IsValid)
        {
            WeakPassword(logger, string.Join("; ", passwordCheck.ToErrors(nameof(FirstAdministratorSeeder)).Select(error => error.Code).Distinct(StringComparer.Ordinal)));
            return null;
        }

        var created = User.Create(id: null, configured.Email, configured.Name, UserRole.Administrator);
        if (!created.TryGetValue(out var administrator))
        {
            InvalidAccount(logger, string.Join("; ", created.Errors.Select(error => error.Code)));
            return null;
        }

        return administrator;
    }

    // template:begin tenancy
    /// <summary>
    /// Puts the seeding scope in the administrator's tenant. A start-up scope has none yet; a scope
    /// that already belongs to another tenant is left alone and nothing is created.
    /// </summary>
    private bool EnterTenant(string tenant)
    {
        if (!tenantContext.IsResolved)
        {
            tenantContext.SetTenant(tenant);
            return true;
        }

        if (string.Equals(tenantContext.TenantId, tenant, StringComparison.Ordinal))
        {
            return true;
        }

        OtherTenant(logger, tenant);
        return false;
    }

    // template:end tenancy
    [LoggerMessage(Level = LogLevel.Information, Message = "No first administrator email is configured (FirstAdministrator:Email); none is created")]
    private static partial void NoEmail(ILogger logger);

    [LoggerMessage(Level = LogLevel.Warning, Message = "No first administrator password is configured (FirstAdministrator:Password); none is created")]
    private static partial void NoPassword(ILogger logger);

    // template:begin tenancy
    [LoggerMessage(Level = LogLevel.Warning, Message = "No tenant is configured for the first administrator (FirstAdministrator:Tenant); none is created")]
    private static partial void NoTenant(ILogger logger);

    // template:end tenancy
    [LoggerMessage(Level = LogLevel.Warning, Message = "The configured first administrator password breaks the password rules ({Codes}); none is created")]
    private static partial void WeakPassword(ILogger logger, string codes);

    [LoggerMessage(Level = LogLevel.Warning, Message = "The configured first administrator is not valid ({Codes}); none is created")]
    private static partial void InvalidAccount(ILogger logger, string codes);

    // template:begin tenancySwap
    [LoggerMessage(Level = LogLevel.Warning, Message = "The seeding scope already belongs to another tenant than {Tenant}; no first administrator is created")]
    private static partial void OtherTenant(ILogger logger, string tenant);

    [LoggerMessage(Level = LogLevel.Warning, Message = "An account with the first administrator's email already exists in tenant {Tenant}; none is created")]
    private static partial void EmailTaken(ILogger logger, string tenant);

    [LoggerMessage(Level = LogLevel.Information, Message = "Created the first administrator of tenant {Tenant}")]
    private static partial void Created(ILogger logger, string tenant);
    // template:end tenancySwap
}
