using System.Net;
using System.Net.Http.Json;
using MMCA.Common.Shared.Auth.Requests;
using MMCA.Common.Shared.Auth.Responses;
using MMCA.Common.Testing.Fixtures;
using MMCA.Helpdesk.Integration.Tests.Infrastructure;

namespace MMCA.Helpdesk.Integration.Tests.Identity;

/// <summary>
/// template:begin tenancySwap
/// Sign-in end to end, against the real API host and real SQL Server: a visitor registers and signs in
/// under the tenant named in <c>X-Tenant-Id</c>; the access token carries the tenant claim and the id; a refresh returns a token that works; an account of one tenant cannot sign in under the
/// other; and the same email registers in both tenants.
/// template:end tenancySwap
/// </summary>
/// <param name="fixture">The booted host and its throwaway databases, shared by the class.</param>
public sealed class SignInEndToEndTests(HelpdeskIntegrationTestFixture fixture)
    : IntegrationTestBase<HelpdeskIntegrationTestFixture>(fixture), IClassFixture<HelpdeskIntegrationTestFixture>
{
    // template:begin tenancy
    private const string FirstTenant = HelpdeskIntegrationTestFixture.FirstTenant;

    private const string SecondTenant = HelpdeskIntegrationTestFixture.SecondTenant;

    // template:end tenancy
    /// <summary>An endpoint of the framework's Auth controller that requires a signed-in caller.</summary>
    private const string SignedInOnlyPath = "Auth/my-sessions";

    [Fact]
    public async Task Register_ThenSignIn_ReturnsATokenThatWorks()
    {
        using var callers = new ApiCallers(Fixture);
        // template:begin tenancySwap
        var registered = await callers.RegisteredMemberAsync(FirstTenant);
        // template:end tenancySwap

        // template:begin tenancySwap
        var signedIn = await callers.SignedInAsync(FirstTenant, registered.Email!, registered.Password!);

        // template:end tenancySwap
        using var response = await signedIn.SendAsync(HttpMethod.Get, SignedInOnlyPath);
        response.StatusCode.Should().Be(HttpStatusCode.OK, "a signed-in member reads their own sessions");
    }

    [Fact]
    // template:begin tenancySwap
    public async Task TheAccessToken_CarriesTheTenantClaimAndTheId()
    // template:end tenancySwap
    {
        using var callers = new ApiCallers(Fixture);

        // template:begin tenancySwap
        var member = await callers.RegisteredMemberAsync(SecondTenant);
        // template:end tenancySwap

        // template:begin tenancy
        member.Claim("tenant_id").Should().Be(SecondTenant, "a signed call resolves its tenant from this claim");
        // template:end tenancy
        member.UserId.Should().BePositive();
    }

    [Fact]
    public async Task WithoutAToken_ASignedInOnlyEndpoint_Answers401()
    {
        using var callers = new ApiCallers(Fixture);

        // template:begin tenancySwap
        using var response = await callers.Visitor(FirstTenant).SendAsync(HttpMethod.Get, SignedInOnlyPath);

        // template:end tenancySwap
        response.StatusCode.Should().Be(HttpStatusCode.Unauthorized);
    }

    [Fact]
    public async Task Refresh_ReturnsAFreshTokenThatWorks()
    {
        using var callers = new ApiCallers(Fixture);
        // template:begin tenancySwap
        var member = await callers.RegisteredMemberAsync(FirstTenant);
        // template:end tenancySwap
        var tokens = member.Tokens!.Value;

        // template:begin tenancySwap
        using var response = await callers.Visitor(FirstTenant).SendAsync(
        // template:end tenancySwap
            HttpMethod.Post,
            "Auth/refresh",
            new RefreshTokenRequest(tokens.AccessToken, tokens.RefreshToken));

        response.StatusCode.Should().Be(HttpStatusCode.OK, await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));
        var refreshed = await response.Content.ReadFromJsonAsync<AuthenticationResponse>(TestContext.Current.CancellationToken);
        refreshed.AccessToken.Should().NotBeNullOrWhiteSpace();
        refreshed.RefreshToken.Should().NotBe(tokens.RefreshToken, "the refresh token rotates");

        var renewed = member.WithTokens(refreshed);
        // template:begin tenancy
        renewed.Claim("tenant_id").Should().Be(FirstTenant, "the refreshed token keeps the tenant claim");
        // template:end tenancy
        using var call = await renewed.SendAsync(HttpMethod.Get, SignedInOnlyPath);
        call.StatusCode.Should().Be(HttpStatusCode.OK, "the refreshed access token is accepted");
    }

    // template:begin tenancy
    [Fact]
    public async Task AnAccountOfOneTenant_CannotSignInUnderTheOther()
    {
        using var callers = new ApiCallers(Fixture);
        var member = await callers.RegisteredMemberAsync(FirstTenant);

        using var underOther = await callers.LoginAsync(SecondTenant, member.Email!, member.Password!);
        using var underOwn = await callers.LoginAsync(FirstTenant, member.Email!, member.Password!);

        underOther.IsSuccessStatusCode.Should().BeFalse("an account belongs to one tenant and signs in only under it");
        underOwn.StatusCode.Should().Be(HttpStatusCode.OK, "the same credentials work under the account's own tenant");
    }

    // template:end tenancy
    // template:begin tenancy
    [Fact]
    public async Task TheSameEmail_RegistersInBothTenants()
    {
        using var callers = new ApiCallers(Fixture);
        var email = ApiCallers.NewEmail();

        var first = await callers.RegisteredMemberAsync(FirstTenant, email);
        var second = await callers.RegisteredMemberAsync(SecondTenant, email);

        first.Claim("tenant_id").Should().Be(FirstTenant);
        second.Claim("tenant_id").Should().Be(SecondTenant);
        second.UserId.Should().NotBe(first.UserId, "two accounts, one per tenant");
    }

    // template:end tenancy
    [Fact]
    // template:begin tenancySwap
    public async Task TheSameEmail_TwiceInOneTenant_IsRefused()
    // template:end tenancySwap
    {
        using var callers = new ApiCallers(Fixture);
        // template:begin tenancySwap
        var member = await callers.RegisteredMemberAsync(FirstTenant);
        // template:end tenancySwap

        // template:begin tenancySwap
        using var again = await callers.RegisterAsync(FirstTenant, member.Email!, ApiCallers.NewPassword());

        // template:end tenancySwap
        again.StatusCode.Should().Be(HttpStatusCode.Conflict);
    }
}
