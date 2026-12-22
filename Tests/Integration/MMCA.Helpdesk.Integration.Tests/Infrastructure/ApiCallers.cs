using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MMCA.Common.Application.Modules;
using MMCA.Common.Shared.Auth.Requests;
using MMCA.Common.Shared.Auth.Responses;

namespace MMCA.Helpdesk.Integration.Tests.Infrastructure;

/// <summary>
/// template:begin tenancySwap
/// The one way every integration test makes a caller of the API: a visitor of a tenant (no token,
/// the tenant named in <c>X-Tenant-Id</c>, as the anonymous sign-in surface needs), a member who
/// registered in a tenant, or the administrator the host seeds from the <c>FirstAdministrator</c>
/// settings. A signed-in caller sends only its bearer token: the tenant comes from the token's tenant
/// claim, which is how the host resolves it for a signed call.
/// template:end tenancySwap
/// </summary>
/// <param name="fixture">The booted host and its throwaway databases.</param>
internal sealed class ApiCallers(HelpdeskIntegrationTestFixture fixture) : IDisposable
{
    /// template:begin tenancy
    /// <summary>The header an anonymous caller names its tenant in (Tenancy:HeaderName).</summary>
    public const string TenantHeader = "X-Tenant-Id";

    // template:end tenancy
    private readonly List<HttpClient> _clients = [];

    /// <summary>A synthetic password that meets the framework's rules, new on every call.</summary>
    /// <returns>The password.</returns>
    public static string NewPassword() => "Aa1!" + Convert.ToHexString(RandomNumberGenerator.GetBytes(12));

    /// <summary>A synthetic email address, new on every call.</summary>
    /// <returns>The address.</returns>
    public static string NewEmail() => "member-" + Guid.NewGuid().ToString("N") + "@example.test";

    /// template:begin tenancySwap
    /// <summary>A caller with no token, in a tenant.</summary>
    /// template:end tenancySwap
    /// template:begin tenancy
    /// <param name="tenant">The tenant the caller names.</param>
    /// template:end tenancy
    /// <returns>The caller.</returns>
    // template:begin tenancySwap
    public ApiCaller Visitor(string tenant) => new(NewClient(), tenant, tokens: null, email: null, password: null);
    // template:end tenancySwap

    /// template:begin tenancySwap
    /// <summary>Registers a new member in a tenant and returns them signed in.</summary>
    /// template:end tenancySwap
    /// template:begin tenancy
    /// <param name="tenant">The tenant.</param>
    /// template:end tenancy
    /// <param name="email">The email, or a new synthetic one.</param>
    /// <returns>The signed-in member.</returns>
    // template:begin tenancySwap
    public async Task<ApiCaller> RegisteredMemberAsync(string tenant, string? email = null)
    // template:end tenancySwap
    {
        email ??= NewEmail();
        var password = NewPassword();
        // template:begin tenancySwap
        using var response = await RegisterAsync(tenant, email, password);
        // template:end tenancySwap
        // template:begin tenancySwap
        response.StatusCode.Should().Be(HttpStatusCode.Created, "a visitor registers in tenant {0}: {1}", tenant, await response.Content.ReadAsStringAsync());
        // template:end tenancySwap
        var tokens = await response.Content.ReadFromJsonAsync<AuthenticationResponse>();
        tokens.AccessToken.Should().NotBeNullOrWhiteSpace();
        // template:begin tenancySwap
        return new ApiCaller(NewClient(), tenant, tokens, email, password);
        // template:end tenancySwap
    }

    /// template:begin tenancySwap
    /// <summary>Posts a registration as a visitor of a tenant and returns the raw answer.</summary>
    /// template:end tenancySwap
    /// template:begin tenancy
    /// <param name="tenant">The tenant.</param>
    /// template:end tenancy
    /// <param name="email">The email.</param>
    /// <param name="password">The password.</param>
    /// <returns>The response.</returns>
    // template:begin tenancySwap
    public Task<HttpResponseMessage> RegisterAsync(string tenant, string email, string password) =>
        Visitor(tenant).SendAsync(HttpMethod.Post, "Auth/register", new RegisterRequest(email, password, "Test", "Member"));
    // template:end tenancySwap

    /// template:begin tenancySwap
    /// <summary>Signs in as a visitor of a tenant and returns the raw answer.</summary>
    /// template:end tenancySwap
    /// template:begin tenancy
    /// <param name="tenant">The tenant.</param>
    /// template:end tenancy
    /// <param name="email">The email.</param>
    /// <param name="password">The password.</param>
    /// <returns>The response.</returns>
    // template:begin tenancySwap
    public Task<HttpResponseMessage> LoginAsync(string tenant, string email, string password) =>
        Visitor(tenant).SendAsync(HttpMethod.Post, "Auth/login", new LoginRequest(email, password));
    // template:end tenancySwap

    /// <summary>Signs an existing account in and returns it as a caller.</summary>
    /// template:begin tenancy
    /// <param name="tenant">The tenant.</param>
    /// template:end tenancy
    /// <param name="email">The email.</param>
    /// <param name="password">The password.</param>
    /// <returns>The signed-in caller.</returns>
    // template:begin tenancySwap
    public async Task<ApiCaller> SignedInAsync(string tenant, string email, string password)
    // template:end tenancySwap
    {
        // template:begin tenancySwap
        using var response = await LoginAsync(tenant, email, password);
        response.StatusCode.Should().Be(HttpStatusCode.OK, "{0} signs in under {1}: {2}", email, tenant, await response.Content.ReadAsStringAsync());
        // template:end tenancySwap
        var tokens = await response.Content.ReadFromJsonAsync<AuthenticationResponse>();
        // template:begin tenancySwap
        return new ApiCaller(NewClient(), tenant, tokens, email, password);
        // template:end tenancySwap
    }

    /// <summary>
    /// The administrator the host seeds from the <c>FirstAdministrator</c> settings, signed in. Every
    /// test starts from an emptied database, so this first runs the Identity module's seeder again,
    /// the same way the host runs it at start-up.
    /// </summary>
    /// <returns>The signed-in administrator.</returns>
    public async Task<ApiCaller> SeededAdministratorAsync()
    {
        var seeders = AppDomain.CurrentDomain.GetAssemblies()
            .Where(assembly => assembly.GetName().Name?.StartsWith("MMCA.Helpdesk.Identity", StringComparison.Ordinal) == true)
            .SelectMany(assembly => assembly.GetTypes())
            .Where(type => type is { IsClass: true, IsAbstract: false } && typeof(IModuleSeeder).IsAssignableFrom(type))
            .Select(type => (IModuleSeeder)Activator.CreateInstance(type)!)
            .Where(seeder => seeder.ModuleName == "Identity")
            .ToList();
        seeders.Should().ContainSingle("the Identity module seeds the first administrator at start-up");
        await seeders[0].SeedAsync(fixture.Services, TestContext.Current.CancellationToken);

        return await SignedInAsync(
            // template:begin tenancy
            HelpdeskIntegrationTestFixture.AdministratorTenant,
            // template:end tenancy
            fixture.AdministratorEmail,
            fixture.AdministratorPassword);
    }

    public void Dispose()
    {
        foreach (var client in _clients)
        {
            client.Dispose();
        }
    }

    private HttpClient NewClient()
    {
        var client = fixture.CreateClient();
        _clients.Add(client);
        return client;
    }
}

/// template:begin tenancySwap
/// <summary>One caller of the API: a visitor of a tenant, or a signed-in account.</summary>
/// template:end tenancySwap
internal sealed class ApiCaller
{
    private readonly HttpClient _client;

    // template:begin tenancySwap
    internal ApiCaller(HttpClient client, string tenant, AuthenticationResponse? tokens, string? email, string? password)
    // template:end tenancySwap
    {
        _client = client;
        // template:begin tenancy
        Tenant = tenant;
        // template:end tenancy
        Tokens = tokens;
        Email = email;
        Password = password;
    }

    /// template:begin tenancy
    /// <summary>Gets the tenant the caller belongs to.</summary>
    public string Tenant { get; }

    /// template:end tenancy
    /// <summary>Gets the tokens of a signed-in caller; null for a visitor.</summary>
    public AuthenticationResponse? Tokens { get; }

    public string? Email { get; }

    public string? Password { get; }

    /// <summary>Gets the account id the access token names (its <c>sub</c> claim).</summary>
    public int UserId => int.Parse(Claim("sub"), CultureInfo.InvariantCulture);

    /// <summary>Reads one claim of the access token's payload.</summary>
    /// <param name="type">The claim type as it appears in the token.</param>
    /// <returns>The value.</returns>
    public string Claim(string type)
    {
        Tokens.Should().NotBeNull("only a signed-in caller has a token");
        var payload = Tokens!.Value.AccessToken.Split('.')[1].Replace('-', '+').Replace('_', '/');
        payload = payload.PadRight(payload.Length + (4 - payload.Length % 4) % 4, '=');
        using var document = JsonDocument.Parse(Encoding.UTF8.GetString(Convert.FromBase64String(payload)));
        document.RootElement.TryGetProperty(type, out var value).Should().BeTrue("the access token carries the {0} claim", type);
        return value.ValueKind == JsonValueKind.String ? value.GetString()! : value.ToString();
    }

    /// <summary>
    /// template:begin tenancySwap
    /// Builds a request as this caller: a visitor names its tenant in the header; a signed-in caller
    /// sends its bearer token and nothing else, so the tenant comes from the token.
    /// template:end tenancySwap
    /// </summary>
    /// <param name="method">The method.</param>
    /// <param name="path">The path, relative to the host.</param>
    /// <returns>The request.</returns>
    public HttpRequestMessage Request(HttpMethod method, string path)
    {
        var request = new HttpRequestMessage(method, new Uri(path, UriKind.Relative));
        if (Tokens is { } tokens)
        {
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", tokens.AccessToken);
            // template:begin tenancySwap
        }
        else
        {
            request.Headers.Add(ApiCallers.TenantHeader, Tenant);
        }

        // template:end tenancySwap
        return request;
    }

    /// <summary>Sends a request as this caller.</summary>
    /// <param name="request">A request built by <see cref="Request"/>.</param>
    /// <returns>The response.</returns>
    public Task<HttpResponseMessage> SendAsync(HttpRequestMessage request) => _client.SendAsync(request, TestContext.Current.CancellationToken);

    /// <summary>Sends a request as this caller, with an optional JSON body.</summary>
    /// <param name="method">The method.</param>
    /// <param name="path">The path.</param>
    /// <param name="body">The body, or null.</param>
    /// <returns>The response.</returns>
    public async Task<HttpResponseMessage> SendAsync(HttpMethod method, string path, object? body = null)
    {
        using var request = Request(method, path);
        if (body is not null)
        {
            request.Content = JsonContent.Create(body, body.GetType());
        }

        return await _client.SendAsync(request, TestContext.Current.CancellationToken);
    }

    /// <summary>A copy of this caller with other tokens (after a refresh).</summary>
    /// <param name="tokens">The new tokens.</param>
    /// <returns>The caller.</returns>
    // template:begin tenancySwap
    public ApiCaller WithTokens(AuthenticationResponse tokens) => new(_client, Tenant, tokens, Email, Password);
    // template:end tenancySwap
}
