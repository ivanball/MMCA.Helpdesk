using System.Globalization;
using MMCA.Common.Domain.Attributes;
using MMCA.Common.Domain.Auth;
using MMCA.Common.Domain.Auth.Credentials;
using MMCA.Common.Domain.Entities;
using MMCA.Common.Domain.Interfaces;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.ValueObjects.Contact;

namespace MMCA.Helpdesk.Identity.Domain.Users;

/// <summary>
/// template:begin tenancySwap
/// A person who signs in. Created through the <see cref="Create"/> factory (returns a
/// <see cref="Result{T}"/>), owned by one tenant (<see cref="ITenantEntity"/>): the same email may
/// hold one account in each tenant, and an account signs in only under its own.
/// template:end tenancySwap
/// <para>
/// The id is database-generated, and nothing listens for a new account, so <see cref="Create"/>
/// raises no domain event. The password material is internal: the framework's sign-in service reads
/// it through <see cref="IAuthUser"/>, and nothing else in the solution has a reason to.
/// </para>
/// </summary>
[IdValueGenerated]
public sealed class User : AuditableAggregateRootEntity<UserIdentifierType>,
    // template:begin tenancy
    ITenantEntity,
    // template:end tenancy
    IPasswordChangeableUser,
    IEmailIdentifiedUser,
    IAnonymizable
{
    /// <summary>The display name an erased account keeps.</summary>
    public const string ErasedName = "Erased account";

    private User(Email email, string name, UserRole role)
    {
        Email = email;
        Name = name;
        Role = role;
        Status = UserLifecycle.Active;
    }

    // For EF Core materialization.
    private User()
    {
        Email = null!;
        Name = string.Empty;
        Role = UserRole.Member;
        Status = UserLifecycle.Active;
    }

    /// <summary>Gets the sign-in address, trimmed and in lower case.</summary>
    [Pii]
    public Email Email { get; private set; }

    /// <summary>Gets the display name ("First Last" for a person who registered).</summary>
    [Pii]
    public string Name { get; private set; }

    /// <summary>Gets what the account may do; its name is the role the access token carries.</summary>
    public UserRole Role { get; private set; }

    /// <summary>Gets whether the account may sign in.</summary>
    public UserLifecycle Status { get; private set; }

    // template:begin tenancy
    /// <summary>
    /// Gets the owning tenant. Written by the framework's tenant interceptor on insert from the tenant
    /// resolved for the scope (a request's, or the one the first-administrator seeder sets); domain
    /// code never assigns it.
    /// </summary>
    public string TenantId { get; private set; } = string.Empty;

    // template:end tenancy
    /// <summary>Gets the password hash; empty while no password is set.</summary>
    [Sensitive]
    internal byte[] PasswordHash { get; private set; } = [];

    /// <summary>Gets the password salt; empty while no password is set.</summary>
    [Sensitive]
    internal byte[] PasswordSalt { get; private set; } = [];

    byte[] IAuthUser.PasswordHash => PasswordHash;

    byte[] IAuthUser.PasswordSalt => PasswordSalt;

    /// <summary>
    /// Creates an active account. Every rule is checked and every refusal is returned together.
    /// </summary>
    /// <param name="id">The id to keep, or null for one the database assigns.</param>
    /// <param name="email">The sign-in address.</param>
    /// <param name="name">The display name.</param>
    /// <param name="role">What the account may do.</param>
    /// <returns>The new account, or the refusals.</returns>
    public static Result<User> Create(UserIdentifierType? id, string email, string name, UserRole role)
    {
        ArgumentNullException.ThrowIfNull(role);

        var emailResult = UserInvariants.EnsureEmailIsValid(email, nameof(Create));
        var validation = Result.Combine(emailResult, UserInvariants.EnsureNameIsValid(name, nameof(Create)));
        if (validation.IsFailure)
        {
            return Result.Failure<User>(validation.Errors);
        }

        return Result.Success(new User(emailResult.Value!, name.Trim(), role)
        {
            Id = id ?? default,
        });
    }

    /// <summary>Sets or replaces the password.</summary>
    /// <param name="newPasswordHash">The hasher's output.</param>
    /// <param name="newPasswordSalt">The salt the hash was made with.</param>
    /// <returns>A success.</returns>
    public Result ChangePassword(byte[] newPasswordHash, byte[] newPasswordSalt)
    {
        ArgumentNullException.ThrowIfNull(newPasswordHash);
        ArgumentNullException.ThrowIfNull(newPasswordSalt);

        PasswordHash = [.. newPasswordHash];
        PasswordSalt = [.. newPasswordSalt];
        return Result.Success();
    }

    /// <summary>
    /// Stops the account from signing in. The row stays (deactivation is a status, not a removal), so
    /// the account's history remains readable.
    /// </summary>
    /// <returns>A success, or the refusal for an account that is already deactivated.</returns>
    public Result Deactivate()
    {
        if (!Equals(Status, UserLifecycle.Active))
        {
            return Result.Failure(Error.Invariant("User.Status.AlreadyDeactivated", "Only an active account can be deactivated.", nameof(Deactivate), nameof(Status)));
        }

        Status = UserLifecycle.Deactivated;
        return Result.Success();
    }

    /// <summary>
    /// Removes the personal data in place for an erasure request (ADR-005): the address becomes a
    /// placeholder unique to this account (so the unique email index still holds), the name a fixed
    /// text, and the password goes, so no password signs in to it again. Only [Pii] members and the
    /// password material move (status is not personal data; <see cref="Deactivate"/> is a separate
    /// step). The row stays, so references and the audit history survive. Idempotent.
    /// </summary>
    /// <returns>A success.</returns>
    public Result Anonymize()
    {
        Email = Email.Create(string.Create(CultureInfo.InvariantCulture, $"erased-{Id}@erased.invalid")).Value!;
        Name = ErasedName;
        PasswordHash = [];
        PasswordSalt = [];
        return Result.Success();
    }
}
