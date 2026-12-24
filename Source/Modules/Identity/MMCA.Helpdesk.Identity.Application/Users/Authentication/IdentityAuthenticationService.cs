using MMCA.Common.Application.Auth;
using MMCA.Common.Application.Auth.Sessions;
using MMCA.Common.Application.Interfaces.Infrastructure.Auth;
using MMCA.Common.Application.Interfaces.Infrastructure.Persistence;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.Auth.Requests;
using MMCA.Common.Shared.Auth.Responses;
using MMCA.Common.Shared.ValueObjects.Contact;
using MMCA.Helpdesk.Identity.Domain.Users;

namespace MMCA.Helpdesk.Identity.Application.Users.Authentication;

/// <summary>
/// The framework's sign-in, registration and session flows over the account table. Registering makes
/// a <see cref="UserRole.Member"/> (an Administrator is only ever seeded); the access token carries the
/// account's role name, which the permission grants key on, and is minted through the session issuer's
/// template:begin tenancySwap
/// token service, the one that adds the tenant claim. Only an active account signs in or refreshes.
/// template:end tenancySwap
/// </summary>
public sealed class IdentityAuthenticationService(
    IUnitOfWork unitOfWork,
    IPasswordHasher passwordHasher,
    ILoginProtectionService loginProtection,
    AuthenticationValidators validators,
    IAuthSessionIssuer sessionIssuer)
    : AuthenticationServiceBase<User>(unitOfWork, passwordHasher, loginProtection, validators, sessionIssuer)
{
    /// <summary>The code answered when an account that is not active tries to sign in or refresh.</summary>
    public const string AccountNotActiveCode = "User.Status.NotActive";

    /// <summary>The code answered for a sign-in through an external provider, which this app does not offer.</summary>
    public const string ExternalLoginUnavailableCode = "User.ExternalLoginUnavailable";

    /// <inheritdoc />
    public override Task<Result<AuthenticationResponse>> ExternalLoginAsync(
        string loginProvider,
        string providerKey,
        string email,
        string firstName,
        string lastName,
        bool emailVerified,
        string? twoFactorCode,
        string? ipAddress,
        string? userAgent,
        CancellationToken cancellationToken = default) =>
        Task.FromResult(Result.Failure<AuthenticationResponse>(Error.Unauthorized(
            ExternalLoginUnavailableCode,
            "Sign-in with another provider is not available.",
            nameof(ExternalLoginAsync))));

    /// <inheritdoc />
    protected override Task<bool> EmailExistsAsync(Email? email, CancellationToken cancellationToken) =>
        email is null
            ? Task.FromResult(false)
            : Repository.ExistsAsync(user => user.Email == email, cancellationToken: cancellationToken);

    /// <inheritdoc />
    protected override Result<User> CreateUser(RegisterRequest request, byte[] passwordHash, byte[] passwordSalt)
    {
        string[] parts = [request.FirstName, request.LastName];
        var name = string.Join(' ', parts.Where(part => !string.IsNullOrWhiteSpace(part)).Select(part => part.Trim()));
        var created = User.Create(id: null, request.Email, name, UserRole.Member);
        if (!created.TryGetValue(out var user))
        {
            return created;
        }

        var password = user.ChangePassword(passwordHash, passwordSalt);
        return password.IsSuccess ? Result.Success(user) : Result.Failure<User>(password.Errors);
    }

    /// <inheritdoc />
    protected override Task<string> GetDisplayNameAsync(User user, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(user);
        return Task.FromResult(user.Name);
    }

    /// <inheritdoc />
    protected override string CreateAccessToken(User user, AccessTokenContext context)
    {
        ArgumentNullException.ThrowIfNull(user);
        return MintAccessToken(user, user.Role.Name, context);
    }

    /// <inheritdoc />
    protected override Task<Result> ValidateLoginCandidateAsync(User untrackedUser, CancellationToken cancellationToken) =>
        Task.FromResult(MustBeActive(untrackedUser, nameof(ValidateLoginCandidateAsync)));

    /// <inheritdoc />
    protected override Task<Result> ValidateRefreshCandidateAsync(User user, CancellationToken cancellationToken) =>
        Task.FromResult(MustBeActive(user, nameof(ValidateRefreshCandidateAsync)));

    private static Result MustBeActive(User user, string source)
    {
        ArgumentNullException.ThrowIfNull(user);
        return Equals(user.Status, UserLifecycle.Active) && !user.IsDeleted
            ? Result.Success()
            : Result.Failure(Error.Unauthorized(AccountNotActiveCode, "This account cannot sign in.", source, nameof(User)));
    }
}
