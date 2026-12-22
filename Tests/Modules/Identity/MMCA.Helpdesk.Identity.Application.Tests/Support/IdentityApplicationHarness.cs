using System.Globalization;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using AwesomeAssertions;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using MMCA.Common.Application.Auth;
using MMCA.Common.Application.Auth.Sessions;
using MMCA.Common.Application.Auth.Validation;
// template:begin tenancy
using MMCA.Common.Application.Interfaces;
// template:end tenancy
using MMCA.Common.Application.Interfaces.Infrastructure.Auth;
using MMCA.Common.Application.Interfaces.Infrastructure.Persistence;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.Auth;
using MMCA.Common.Shared.Auth.Responses;
using MMCA.Helpdesk.Identity.Application.Users.Authentication;
using MMCA.Helpdesk.Identity.Domain.Users;
using MMCA.Helpdesk.Identity.Infrastructure.Persistence.Seeding;
using Moq;

namespace MMCA.Helpdesk.Identity.Application.Tests.Support;

/// <summary>
/// Builds the Identity sign-in service and the first-administrator seeder the way the host's container
/// would (<see cref="ActivatorUtilities"/>), over the in-memory account store and doubles for the
/// framework services they take: login protection (always lets the call through), the password
/// hasher (deterministic), the session issuer and its token service (recording every token minted).
/// <para>
/// The container also holds a SECOND token service, <see cref="UnstampedTokens"/>, registered as
/// template:begin tenancySwap
/// <see cref="ITokenService"/>. The host's session issuer wraps the token service in the one that adds
/// the tenant claim, so an access token minted through any other token service carries no tenant. A
/// test that finds a token minted there has caught exactly that mistake.
/// template:end tenancySwap
/// </para>
/// </summary>
internal sealed class IdentityApplicationHarness : IDisposable
{
    // template:begin tenancy
    public const string FirstTenant = "acme";
    public const string SecondTenant = "globex";

    // template:end tenancy
    private ServiceProvider? _provider;

    public IdentityApplicationHarness()
    {
        // template:begin tenancySwap
        Database = new InMemoryAccountStore(Tenant);

        // template:end tenancySwap
        Protection.Setup(p => p.CheckLockoutAsync(It.IsAny<string>(), It.IsAny<string?>(), It.IsAny<CancellationToken>())).ReturnsAsync(Result.Success());
        Protection.Setup(p => p.CheckRegistrationRateLimitAsync(It.IsAny<string?>(), It.IsAny<CancellationToken>())).ReturnsAsync(Result.Success());

        Tokens
            .Setup(t => t.GenerateAccessToken(It.IsAny<int>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<IEnumerable<Claim>?>()))
            .Returns((int userId, string email, string role, string fullName, IEnumerable<Claim>? _) =>
            {
                // template:begin tenancySwap
                IssuedTokens.Add(new IssuedToken(userId, email, role, fullName, Tenant.TenantId));
                // template:end tenancySwap
                return "access-" + userId.ToString(CultureInfo.InvariantCulture);
            });
        UnstampedTokens
            .Setup(t => t.GenerateAccessToken(It.IsAny<int>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<string>(), It.IsAny<IEnumerable<Claim>?>()))
            .Returns((int userId, string _, string _, string _, IEnumerable<Claim>? _) =>
            {
                UnstampedIssues++;
                return "unstamped-" + userId.ToString(CultureInfo.InvariantCulture);
            });

        Sessions.SetupGet(s => s.TokenService).Returns(Tokens.Object);
        Sessions
            .Setup(s => s.IssueAsync(It.IsAny<int>(), It.IsAny<Func<Guid, string>>(), It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
            .Returns((int _, Func<Guid, string> mint, string? _, string? _, CancellationToken _) =>
                Task.FromResult(Result.Success(new AuthenticationResponse(mint(Guid.NewGuid()), NewOpaqueValue(), DateTime.UtcNow.AddMinutes(15)))));
        Sessions
            .Setup(s => s.RotateAsync(It.IsAny<int>(), It.IsAny<string>(), It.IsAny<Func<Guid, string>>(), It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()))
            .Returns((int _, string _, Func<Guid, string> mint, string? _, string? _, CancellationToken _) =>
                Task.FromResult(Result.Success(new AuthenticationResponse(mint(Guid.NewGuid()), NewOpaqueValue(), DateTime.UtcNow.AddMinutes(15)))));
        Sessions
            .Setup(s => s.MintForSession(It.IsAny<Guid>(), It.IsAny<string?>(), It.IsAny<Func<string>>()))
            .Returns((Guid _, string? _, Func<string> mint) => mint());
        Sessions
            .Setup(s => s.MintForSession(It.IsAny<Guid>(), It.IsAny<string?>(), It.IsAny<DateTimeOffset?>(), It.IsAny<Func<string>>()))
            .Returns((Guid _, string? _, DateTimeOffset? _, Func<string> mint) => mint());
    }

    /// template:begin tenancy
    /// <summary>Gets the request scope's tenant; starts with none resolved.</summary>
    public SwitchableTenantContext Tenant { get; } = new();

    // template:end tenancy
    public InMemoryAccountStore Database { get; }

    public Mock<ILoginProtectionService> Protection { get; } = new();

    /// template:begin tenancySwap
    /// <summary>Gets the token service the session issuer hands out (the tenant-stamping one in the host).</summary>
    /// template:end tenancySwap
    public Mock<ITokenService> Tokens { get; } = new();

    /// template:begin tenancySwap
    /// <summary>Gets a token service registered directly in the container, which in the host stamps no tenant.</summary>
    /// template:end tenancySwap
    public Mock<ITokenService> UnstampedTokens { get; } = new();

    public int UnstampedIssues { get; private set; }

    public Mock<IAuthSessionIssuer> Sessions { get; } = new();

    public FakePasswordHasher Passwords { get; } = new();

    public RecordingLoggerProvider Logs { get; } = new();

    /// <summary>Gets every access token minted through the session issuer's token service.</summary>
    public List<IssuedToken> IssuedTokens { get; } = [];

    /// <summary>Gets or sets the first-administrator settings, registered as options when set.</summary>
    public FirstAdministratorSettings? FirstAdministrator { get; set; }

    /// <summary>A synthetic password that meets the framework's rules, new on every call.</summary>
    /// <returns>The password.</returns>
    public static string NewValidPassword() =>
        "Aa1!" + Convert.ToHexString(RandomNumberGenerator.GetBytes(12));

    /// template:begin tenancySwap
    /// <summary>Seeds a saved account with a password, in a tenant.</summary>
    /// template:end tenancySwap
    /// <param name="email">The email.</param>
    /// <param name="role">The role.</param>
    /// template:begin tenancy
    /// <param name="tenantId">The owning tenant.</param>
    /// template:end tenancy
    /// <param name="password">The password, or null for none.</param>
    /// <returns>The saved account.</returns>
    // template:begin tenancySwap
    public User SeedAccount(string email, UserRole role, string tenantId, string? password = null)
    // template:end tenancySwap
    {
        var created = User.Create(id: null, email, "Seeded Person", role);
        created.IsSuccess.Should().BeTrue("the harness seeds a valid account");
        var user = created.Value!;
        if (password is not null)
        {
            var (hash, salt) = Passwords.HashPassword(password);
            user.ChangePassword(hash, salt).IsSuccess.Should().BeTrue();
        }

        // template:begin tenancySwap
        return Database.Seed(user, tenantId);
        // template:end tenancySwap
    }

    /// <summary>The module's authentication service, as the host's container would build it.</summary>
    /// <returns>The service.</returns>
    public IdentityAuthenticationService Authentication() =>
        ActivatorUtilities.CreateInstance<IdentityAuthenticationService>(Scope());

    /// <summary>Builds a module type over the harness services, as the host's container would.</summary>
    /// <typeparam name="T">The type to build.</typeparam>
    /// <returns>The instance.</returns>
    public T Create<T>() => ActivatorUtilities.CreateInstance<T>(Scope());

    /// <summary>Makes the token service read a presented (expired) access token as this account's.</summary>
    /// <param name="accessToken">The token text.</param>
    /// <param name="userId">The account the token names.</param>
    public void TokenNames(string accessToken, int userId)
    {
        var id = userId.ToString(CultureInfo.InvariantCulture);
        var principal = new ClaimsPrincipal(new ClaimsIdentity(
            [new Claim(AuthClaimTypes.Subject, id), new Claim(ClaimTypes.NameIdentifier, id)],
            "Bearer"));
        Tokens.Setup(t => t.GetPrincipalFromExpiredToken(accessToken)).Returns(principal);
        UnstampedTokens.Setup(t => t.GetPrincipalFromExpiredToken(accessToken)).Returns(principal);
    }

    public void Dispose()
    {
        _provider?.Dispose();
        Logs.Dispose();
    }

    private static string NewOpaqueValue() => Convert.ToBase64String(RandomNumberGenerator.GetBytes(32));

    private IServiceProvider Scope()
    {
        _provider ??= Build();
        return _provider.CreateScope().ServiceProvider;
    }

    private ServiceProvider Build()
    {
        var services = new ServiceCollection();
        services.AddLogging(logging => logging.AddProvider(Logs));
        // template:begin tenancy
        services.AddSingleton<ITenantContext>(Tenant);
        // template:end tenancy
        services.AddSingleton<IUnitOfWork>(Database);
        services.AddSingleton(Protection.Object);
        services.AddSingleton(UnstampedTokens.Object);
        services.AddSingleton(Sessions.Object);
        services.AddSingleton<IPasswordHasher>(Passwords);
        services.AddSingleton(sp => new AuthenticationValidators(
            new LoginRequestValidator(),
            new RegisterRequestValidator(),
            new RefreshTokenRequestValidator(),
            sp.GetRequiredService<ILoggerFactory>()));
        services.AddSingleton(TimeProvider.System);
        if (FirstAdministrator is not null)
        {
            services.AddSingleton(Options.Create(FirstAdministrator));
        }

        return services.BuildServiceProvider();
    }
}

/// template:begin tenancySwap
/// <summary>One access token as it was minted, with the tenant the scope had resolved at the time.</summary>
/// template:end tenancySwap
// template:begin tenancySwap
internal sealed record IssuedToken(int UserId, string Email, string Role, string FullName, string? ScopeTenant);
// template:end tenancySwap

/// <summary>A deterministic password hasher: the hash is the password's bytes behind a marker.</summary>
internal sealed class FakePasswordHasher : IPasswordHasher
{
    private static readonly byte[] Salt = [7];

    public (byte[] Hash, byte[] Salt) HashPassword(string password) =>
        ([.. Encoding.UTF8.GetBytes("h:" + password)], [.. Salt]);

    public bool VerifyPassword(string password, byte[] hash, byte[] salt) =>
        hash is { Length: > 0 } && hash.AsSpan().SequenceEqual(Encoding.UTF8.GetBytes("h:" + password));
}
