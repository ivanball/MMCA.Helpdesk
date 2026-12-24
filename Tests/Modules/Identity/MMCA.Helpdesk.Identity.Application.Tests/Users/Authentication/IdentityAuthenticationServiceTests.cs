using AwesomeAssertions;
using MMCA.Common.Application.Auth;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.Auth;
using MMCA.Common.Shared.Auth.Requests;
using MMCA.Helpdesk.Identity.Application.Tests.Support;
using MMCA.Helpdesk.Identity.Application.Users.Authentication;
using MMCA.Helpdesk.Identity.Domain.Users;
using MMCA.Helpdesk.Identity.Shared.Users;
using Moq;

namespace MMCA.Helpdesk.Identity.Application.Tests.Users.Authentication;

/// <summary>
/// The sign-in service over the framework base: registering makes a Member, the access token carries
/// template:begin tenancySwap
/// the id, email, role name and display name and is minted through the session issuer's token service
/// (the one that adds the tenant claim), only an active, not-removed account signs in or refreshes,
/// accounts are owned by one tenant, and an external provider sign-in is refused.
/// template:end tenancySwap
/// </summary>
public sealed class IdentityAuthenticationServiceTests : IDisposable
{
    private const string Email = "robin.example@example.test";
    private const string NotActive = "User.Status.NotActive";

    private readonly IdentityApplicationHarness _harness = new();
    private readonly string _password = IdentityApplicationHarness.NewValidPassword();

    // template:begin tenancy
    public IdentityAuthenticationServiceTests() => _harness.Tenant.StartNewScope(IdentityApplicationHarness.FirstTenant);

    // template:end tenancy
    [Fact]
    public void Service_IsTheFrameworkAuthenticationService() =>
        typeof(IdentityAuthenticationService).Should().BeAssignableTo<IAuthenticationService>()
            .And.BeDerivedFrom<AuthenticationServiceBase<User>>();

    [Fact]
    public async Task Register_CreatesAMember_AndReturnsTokens()
    {
        var result = await _harness.Authentication().RegisterAsync(Registration(Email), cancellationToken: Ct);

        result.IsSuccess.Should().BeTrue(Codes(result));
        result.Value.AccessToken.Should().NotBeNullOrWhiteSpace();
        result.Value.RefreshToken.Should().NotBeNullOrWhiteSpace();
        var user = _harness.Database.Users.AllRows.Should().ContainSingle().Subject;
        user.Role.Should().Be(UserRole.Member, "self-registration never makes an administrator");
        user.Status.Should().Be(UserLifecycle.Active);
        user.Email.Value.Should().Be(Email);
        user.Name.Should().Be("Robin Example", "the display name is the first and last name the person gave");
        _harness.Passwords.VerifyPassword(_password, user.PasswordHash, user.PasswordSalt).Should().BeTrue("the hasher's output is what is stored");
    }

    [Fact]
    public async Task Register_TheAccessTokenCarriesIdEmailRoleNameAndDisplayName()
    {
        var result = await _harness.Authentication().RegisterAsync(Registration(Email), cancellationToken: Ct);

        result.IsSuccess.Should().BeTrue(Codes(result));
        var user = _harness.Database.Users.AllRows.Single();
        var token = _harness.IssuedTokens.Should().ContainSingle().Subject;
        token.UserId.Should().Be(user.Id);
        token.Email.Should().Be(Email);
        token.Role.Should().Be(UserRoleName.Member, "the token carries the role NAME, which the permission grants are keyed by");
        token.FullName.Should().Be(user.Name);
    }

    // template:begin tenancy
    [Fact]
    public async Task Register_MintsThroughTheSessionIssuersTokenService_SoTheTenantClaimIsAdded()
    {
        var result = await _harness.Authentication().RegisterAsync(Registration(Email), cancellationToken: Ct);

        result.IsSuccess.Should().BeTrue(Codes(result));
        _harness.UnstampedIssues.Should().Be(0,
            "only the session issuer's token service adds the tenant claim; a token minted through any other carries no tenant");
        _harness.IssuedTokens.Should().ContainSingle().Which.ScopeTenant.Should().Be(IdentityApplicationHarness.FirstTenant);
    }

    // template:end tenancy
    [Fact]
    // template:begin tenancySwap
    public async Task Register_WithAnEmailAlreadyUsedInTheSameTenant_IsRefused()
    // template:end tenancySwap
    {
        // template:begin tenancySwap
        _harness.SeedAccount(Email, UserRole.Member, IdentityApplicationHarness.FirstTenant, IdentityApplicationHarness.NewValidPassword());

        // template:end tenancySwap
        var result = await _harness.Authentication().RegisterAsync(Registration(" Robin.Example@Example.TEST "), cancellationToken: Ct);

        result.IsFailure.Should().BeTrue();
        result.Errors.Should().Contain(e => e.Code == AuthErrorCodes.EmailAlreadyExists && e.Type == ErrorType.Conflict);
        _harness.Database.Users.AllRows.Should().ContainSingle("nothing is added for a refused registration");
        _harness.IssuedTokens.Should().BeEmpty();
    }

    // template:begin tenancy
    [Fact]
    public async Task Register_WithAnEmailUsedOnlyInAnotherTenant_IsAccepted()
    {
        _harness.SeedAccount(Email, UserRole.Member, IdentityApplicationHarness.SecondTenant, IdentityApplicationHarness.NewValidPassword());

        var result = await _harness.Authentication().RegisterAsync(Registration(Email), cancellationToken: Ct);

        result.IsSuccess.Should().BeTrue("each tenant has its own accounts, so the same email may register in both: " + Codes(result));
        _harness.Database.Users.AllRows.Where(user => user.Email.Value == Email)
            .Select(user => user.TenantId)
            .Should().BeEquivalentTo(IdentityApplicationHarness.FirstTenant, IdentityApplicationHarness.SecondTenant);
    }

    // template:end tenancy
    [Fact]
    public async Task Login_ActiveAccount_ReturnsTokensCarryingItsClaims()
    {
        // template:begin tenancySwap
        var user = _harness.SeedAccount(Email, UserRole.Administrator, IdentityApplicationHarness.FirstTenant, _password);

        // template:end tenancySwap
        var result = await _harness.Authentication().LoginAsync(new LoginRequest(Email, _password), cancellationToken: Ct);

        result.IsSuccess.Should().BeTrue(Codes(result));
        result.Value.AccessToken.Should().NotBeNullOrWhiteSpace();
        var token = _harness.IssuedTokens.Should().ContainSingle().Subject;
        // template:begin tenancySwap
        token.Should().Be(new IssuedToken(user.Id, Email, UserRoleName.Administrator, user.Name, IdentityApplicationHarness.FirstTenant));
        // template:end tenancySwap
        _harness.UnstampedIssues.Should().Be(0);
    }

    [Fact]
    public async Task Login_WrongPassword_IsRefused()
    {
        // template:begin tenancySwap
        _harness.SeedAccount(Email, UserRole.Member, IdentityApplicationHarness.FirstTenant, _password);

        // template:end tenancySwap
        var result = await _harness.Authentication().LoginAsync(new LoginRequest(Email, IdentityApplicationHarness.NewValidPassword()), cancellationToken: Ct);

        result.IsFailure.Should().BeTrue();
        _harness.IssuedTokens.Should().BeEmpty();
    }

    [Fact]
    public async Task Login_DeactivatedAccount_IsRefusedAsNotActive()
    {
        // template:begin tenancySwap
        var user = _harness.SeedAccount(Email, UserRole.Member, IdentityApplicationHarness.FirstTenant, _password);
        // template:end tenancySwap
        user.Deactivate().IsSuccess.Should().BeTrue();

        var result = await _harness.Authentication().LoginAsync(new LoginRequest(Email, _password), cancellationToken: Ct);

        result.IsFailure.Should().BeTrue();
        result.Errors.Should().ContainSingle().Which.Should().Match<Error>(e => e.Code == NotActive && e.Type == ErrorType.Unauthorized);
        _harness.IssuedTokens.Should().BeEmpty();
    }

    [Fact]
    public async Task Login_RemovedAccount_IsRefused()
    {
        // template:begin tenancySwap
        var user = _harness.SeedAccount(Email, UserRole.Member, IdentityApplicationHarness.FirstTenant, _password);
        // template:end tenancySwap
        user.Delete().IsSuccess.Should().BeTrue();

        var result = await _harness.Authentication().LoginAsync(new LoginRequest(Email, _password), cancellationToken: Ct);

        result.IsFailure.Should().BeTrue("a removed account never signs in");
        _harness.IssuedTokens.Should().BeEmpty();
    }

    // template:begin tenancy
    [Fact]
    public async Task Login_AccountOfAnotherTenant_IsRefused()
    {
        _harness.SeedAccount(Email, UserRole.Member, IdentityApplicationHarness.SecondTenant, _password);

        var result = await _harness.Authentication().LoginAsync(new LoginRequest(Email, _password), cancellationToken: Ct);

        result.IsFailure.Should().BeTrue("an account belongs to one tenant and signs in only under it");
        _harness.IssuedTokens.Should().BeEmpty();
    }

    // template:end tenancy
    [Fact]
    public async Task Refresh_ActiveAccount_ReturnsAFreshToken()
    {
        // template:begin tenancySwap
        var user = _harness.SeedAccount(Email, UserRole.Member, IdentityApplicationHarness.FirstTenant, _password);
        // template:end tenancySwap
        var presented = "expired-" + Guid.NewGuid().ToString("N");
        _harness.TokenNames(presented, user.Id);

        var result = await _harness.Authentication().RefreshTokenAsync(new RefreshTokenRequest(presented, Guid.NewGuid().ToString("N")), cancellationToken: Ct);

        result.IsSuccess.Should().BeTrue(Codes(result));
        result.Value.AccessToken.Should().NotBeNullOrWhiteSpace();
        _harness.IssuedTokens.Should().ContainSingle().Which.UserId.Should().Be(user.Id);
        // template:begin tenancySwap
        _harness.UnstampedIssues.Should().Be(0, "the refreshed token must carry the tenant claim too");
        // template:end tenancySwap
    }

    [Fact]
    public async Task Refresh_DeactivatedAccount_IsRefusedAsNotActive()
    {
        // template:begin tenancySwap
        var user = _harness.SeedAccount(Email, UserRole.Member, IdentityApplicationHarness.FirstTenant, _password);
        // template:end tenancySwap
        user.Deactivate().IsSuccess.Should().BeTrue();
        var presented = "expired-" + Guid.NewGuid().ToString("N");
        _harness.TokenNames(presented, user.Id);

        var result = await _harness.Authentication().RefreshTokenAsync(new RefreshTokenRequest(presented, Guid.NewGuid().ToString("N")), cancellationToken: Ct);

        result.IsFailure.Should().BeTrue();
        result.Errors.Should().ContainSingle().Which.Should().Match<Error>(e => e.Code == NotActive && e.Type == ErrorType.Unauthorized);
        _harness.Sessions.Verify(
            s => s.RotateAsync(It.IsAny<int>(), It.IsAny<string>(), It.IsAny<Func<Guid, string>>(), It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<CancellationToken>()),
            Times.Never,
            "a deactivated account's session is not rotated");
        _harness.IssuedTokens.Should().BeEmpty();
    }

    [Fact]
    public async Task Refresh_RemovedAccount_IsRefused()
    {
        // template:begin tenancySwap
        var user = _harness.SeedAccount(Email, UserRole.Member, IdentityApplicationHarness.FirstTenant, _password);
        // template:end tenancySwap
        user.Delete().IsSuccess.Should().BeTrue();
        var presented = "expired-" + Guid.NewGuid().ToString("N");
        _harness.TokenNames(presented, user.Id);

        var result = await _harness.Authentication().RefreshTokenAsync(new RefreshTokenRequest(presented, Guid.NewGuid().ToString("N")), cancellationToken: Ct);

        result.IsFailure.Should().BeTrue();
        _harness.IssuedTokens.Should().BeEmpty();
    }

    [Fact]
    public async Task ExternalLogin_IsRefused_AsUnavailable()
    {
        var result = await _harness.Authentication().ExternalLoginAsync(
            "SomeProvider",
            Guid.NewGuid().ToString("N"),
            Email,
            "Robin",
            "Example",
            emailVerified: true,
            twoFactorCode: null,
            ipAddress: null,
            userAgent: null,
            cancellationToken: Ct);

        result.IsFailure.Should().BeTrue();
        result.Errors.Should().Contain(e => e.Code == "User.ExternalLoginUnavailable");
        _harness.Database.Users.AllRows.Should().BeEmpty("no account is made for an external provider");
        _harness.IssuedTokens.Should().BeEmpty();
    }

    [Fact]
    public async Task ExternalLogin_ForAnExistingAccount_IsStillRefused()
    {
        // template:begin tenancySwap
        _harness.SeedAccount(Email, UserRole.Member, IdentityApplicationHarness.FirstTenant, _password);

        // template:end tenancySwap
        var result = await _harness.Authentication().ExternalLoginAsync(
            "SomeProvider",
            Guid.NewGuid().ToString("N"),
            Email,
            "Robin",
            "Example",
            emailVerified: true,
            twoFactorCode: null,
            ipAddress: null,
            userAgent: null,
            cancellationToken: Ct);

        result.IsFailure.Should().BeTrue();
        result.Errors.Should().Contain(e => e.Code == "User.ExternalLoginUnavailable");
        _harness.IssuedTokens.Should().BeEmpty();
    }

    public void Dispose() => _harness.Dispose();

    private static CancellationToken Ct => TestContext.Current.CancellationToken;

    private RegisterRequest Registration(string email) => new(email, _password, "Robin", "Example");

    private static string Codes<T>(Result<T> result) => string.Join("; ", result.Errors.Select(e => e.Code));
}
