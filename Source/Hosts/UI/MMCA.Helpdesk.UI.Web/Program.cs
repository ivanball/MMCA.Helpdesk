using MMCA.Common.API.Startup;
using MMCA.Common.Aspire;
using MMCA.Common.Aspire.Security;
using MMCA.Common.Azure;
using MMCA.Common.UI;
// template:begin notifications
using MMCA.Common.UI.Notifications;
// template:end notifications
using MMCA.Common.UI.Services.Auditing;
// template:begin signIn
using MMCA.Common.UI.Services.Auth;
// template:end signIn
using MMCA.Common.UI.Services.Capabilities;
// template:begin spanish
using MMCA.Common.UI.Services.Culture;
// template:end spanish
using MMCA.Common.UI.Theme;
using MMCA.Common.UI.Web;
using MMCA.Common.UI.Web.Hardening;
using MMCA.Common.UI.Web.Hosting;
using MMCA.Common.UI.Web.Pwa;
using MMCA.Helpdesk.UI.Web.Components;
// template:begin signIn
using MMCA.Helpdesk.UI.Web.Hosting;
// template:end signIn
using MMCA.Helpdesk.UI.Web.Services;
using MudBlazor.Services;

var builder = WebApplication.CreateBuilder(args);

// Azure start-up wiring (MMCA.Common.Azure.Startup), each call inert until its own setting is present,
// exactly as in the API host: KeyVault:Uri first so everything below reads the vault, the exporter
// after AddServiceDefaults, and the persisted key ring (DataProtection:BlobStorageUri) that keeps
// circuits and antiforgery tokens readable across a restart or a second replica.
builder.AddAzureKeyVaultConfiguration();

// OpenTelemetry, health checks, service discovery, and HTTP resilience (MMCA.Common.Aspire).
builder.AddServiceDefaults();
builder.AddAzureMonitorExporter();
builder.AddAzureDataProtection();

// Own-host UI hardening (ADR-088), called piece by piece because this host does not take the composed
// AddMmcaBlazorWebHost (that call also wires cookie sign-in, the same-origin API proxy and AddUIShared,
// which this host registers itself where it uses them). Every piece reads its own configuration section and runs
// on the framework defaults when the section is absent:
//   RetentionFrom + AddBoundedBlazorCircuits  the circuit ceiling (BlazorCircuitLimits): a bound on
//       disconnected circuits kept for reconnect, and on concurrently ACTIVE ones, so a loop over the
//       negotiate endpoint cannot pile up live render state until the process runs out of memory.
//   AddUiRateLimiting  the edge limiter (UiRateLimiting): a per-client-IP window chained with a
//       replica-wide concurrency ceiling, answering 429 with Retry-After.
//   AddCommonSecurityHeaders  nosniff, frame denial, the referrer and permissions policies, HSTS
//       outside Development, and the framework's default Blazor-compatible Content-Security-Policy
//       (SecurityHeaders section).
builder.Services.AddRazorComponents()
    .AddInteractiveServerComponents(BlazorCircuitLimitExtensions.RetentionFrom(builder.Configuration));
builder.Services.AddBoundedBlazorCircuits();
builder.Services.AddUiRateLimiting(builder.Configuration);
builder.Services.AddCommonSecurityHeaders(builder.Configuration);

builder.Services.AddMudServices();

// The vendor-neutral toast and confirm-dialog facades (IToastService, IAppDialogService) the Tickets
// pages inject. AddUIShared registers the same pair with TryAdd where sign-in brings it in; they are
// registered here on their own, over the Mud services above, so the pages work whether or not it runs.
builder.Services.AddCommonUiFacades();

// The browser capabilities (MMCA.Common.UI): share, clipboard, announcements, connectivity, local
// preferences and cache, and ISensitiveFileSaver, which saves a file the page built (an export) in the
// visitor's browser through the package's own file-download.js module, served by MapStaticAssets, so
// App.razor needs no script tag. AddMmcaBlazorWebHost would make this call after AddUIShared; here it
// comes first, and AddUIShared (where sign-in brings it in) only TryAdds its null defaults, so the
// browser implementations stand. Without this call a page that injects the saver fails to render.
builder.Services.AddBrowserDeviceCapabilities();

// Internationalization (ADR-027) + Day/Dark theme (ADR-028). Every display string resolves through
// IStringLocalizer and the .resx resources beside each page, so adding a language is a resource file
// plus the culture wiring below, never a page edit.
builder.Services.AddLocalization();
builder.Services.AddScoped<ThemeService>();

// template:begin spanish
// CultureSwitcher delegates the actual switch to ICultureApplier. AddUIShared only TryAdds one, so the
// Blazor Web default is registered here whether or not sign-in brings AddUIShared in. It
// navigates to the /culture/set endpoint mapped below. That endpoint and the request-localization
// middleware come from the shared MMCA.Common.API helpers (reached through MMCA.Common.UI.Web), so the
// SupportedCultures allowlist and the Development-only pseudo locale are the framework's, not a copy.
builder.Services.AddScoped<ICultureApplier, EndpointCultureApplier>();

// template:end spanish
// Server-side typed client to the API. The base address ("https+http://web") comes from config so
// the service-discovery handler (from AddServiceDefaults) resolves the "web" API resource at runtime.
var apiBaseAddress = builder.Configuration["Api:BaseAddress"]
    ?? throw new InvalidOperationException("Api:BaseAddress is not configured.");
// template:begin notifications
// Live messages: the hub client opens its own WebSocket on the API address, which refuses the
// discovery name, so where the orchestrator injected the API's concrete endpoint (services:web:https:0,
// else services:web:http:0) that endpoint is the address from here on, for every use below
// (Hosting/ApiAddress.cs). Otherwise the configured address stands.
apiBaseAddress = ApiAddress.Resolve(builder.Configuration, apiBaseAddress);
// template:end notifications
// Per-visitor anonymous metering at the API (MMCA.Common 1.344.0). The API counts anonymous requests
// per client address (RateLimiting:AnonymousPermitLimit), and every call this client makes leaves
// from this host's one address, so without the two pieces below every visitor shares one window:
//   AddBrowserOriginForwarding  stamps each call with the visitor behind the render: X-Forwarded-For
//       with the address this host's forwarded-headers step resolved (never a client-sent header
//       copied verbatim) and User-Agent with the browser's. Nothing is sent when no request is in scope.
//   AddTrustedCallerHeader  presents GatewayRateLimiting:TrustedCallerSecret on calls to the origin
//       in Api:ApiEndpoint. The API, holding the same value as RateLimiting:TrustedCallerSecret, then
//       believes the forwarded address and counts each visitor in its own window; from any other
//       sender it never reads X-Forwarded-For there. With no secret configured it registers nothing,
//       and the API counts this host as one client, exactly as before.
// The framework reads the API origin from Api:ApiEndpoint, while this host names its address
// Api:BaseAddress. The value is copied across rather than configured twice, so the origin the secret
// template:begin notificationsSwap
// is gated on is always the address this client calls. Where the orchestrator injected the API's
// endpoint, that endpoint is the address, so the gate matches it; otherwise the gate runs ahead of
// service discovery and matches the unresolved "https+http://web", not the endpoint discovery
// resolves it to.
// template:end notificationsSwap
builder.Configuration.AddInMemoryCollection([new KeyValuePair<string, string?>("Api:ApiEndpoint", apiBaseAddress)]);
builder.Services.AddTrustedCallerHeader(builder.Configuration);

// template:begin signIn
// Sign-in (the API's Identity module): the framework's cookie session, its same-origin handoff and the
// authentication state the pages read. Hosting/SignInHosting.cs says what each piece does.
builder.Services.AddSignIn(builder.Configuration, apiBaseAddress);

// template:end signIn
// template:begin notifications
// Live messages: the hub client and the shared notification state the framework's
// NotificationListener in the main layout injects. The listener connects, for a signed-in person only,
// to the API host's hub at Api:ApiEndpoint (copied from Api:BaseAddress above) plus
// /hubs/notifications, carrying that person's access token from the circuit's token store, and turns
// template:begin notificationsExampleSwap
// each message (a ticket's new status, sent to its requester) into a toast.
// template:end notificationsExampleSwap
builder.Services.AddNotificationUI();

// template:end notifications
// template:begin tenancy
// Multi-tenancy demo: the organisation comes from the address the visitor used. The API resolves the
// tenant from a claim first, then the X-Tenant-Id header, and trusts that header only because this
// server-side client is its one caller. AddTenantFromBrowserHost sets the header on every call from
// the visitor's host name, looked up in BrowserHostTenants:Hosts (a list of Host and Tenant pairs):
// in Development, https://localhost:<port> browses acme and https://globex.localhost:<port> browses
// globex, the tenant whose rows live in their own database, side by side with no other change. It
// removes any tenant header set elsewhere on this client, sends none for a host the list does not
// name (the API then refuses the call, since Tenancy:RequireTenant is on), and fails the boot when
// the list is empty or malformed. The list lives in appsettings.Development.json, so a deployment
// supplies its own addresses (BrowserHostTenants__Hosts__0__Host, __0__Tenant, and so on) and
// inherits no local one.
// template:end tenancy
// template:begin signInSwap
// AuthDelegatingHandler (registered by AddUIShared) puts the signed-in person's access token on each
// call as the bearer, read from the circuit's token store over the session cookie; a visitor's call
// carries none.
builder.Services.AddHttpClient<HelpdeskApiClient>(client => client.BaseAddress = new Uri(apiBaseAddress))
    .AddBrowserOriginForwarding()
    // template:begin spanish
    // Sends the page's language as Accept-Language, so the API answers its error texts in it.
    .AddHttpMessageHandler<CultureDelegatingHandler>()
    // template:end spanish
    // template:begin tenancy
    .AddTenantFromBrowserHost(builder.Configuration)
    // template:end tenancy
    .AddHttpMessageHandler<AuthDelegatingHandler>();
// template:end signInSwap

// The ticket history page renders the framework's AuditHistoryPanel over IAuditHistoryUIService, the
// framework's client for its audit-history endpoint. AddAuditHistoryUI is deliberately NOT called: the
// typed client above implements the interface instead, so the history read leaves through the same
// template:begin tenancySwap
// handlers as every other call (tenant header, visitor forwarding, bearer). (AddAuditHistoryUI keeps a
// template:end tenancySwap
// registration made before it, so adding it later changes nothing.)
builder.Services.AddTransient<IAuditHistoryUIService>(services => services.GetRequiredService<HelpdeskApiClient>());

var app = builder.Build();

// Forwarded headers FIRST: behind an ingress every request arrives from the proxy, and the rate
// limiter below keys on the client address, so without this every visitor would share the proxy's
// bucket. The security headers and HTTPS redirection read the forwarded scheme too.
app.UseCommonUiForwardedHeaders();
app.UseCommonSecurityHeaders();

// Ahead of the exception handler, so a throttled request answers 429 without rendering a page.
app.UseUiRateLimiting();

// template:begin signIn
// Nothing under the same-origin proxy's path prefix (/api) is served, ahead of the session refresh and
// the proxy's route, so no such request reaches the API (Hosting/ApiPrefixRefusal.cs).
app.UseApiPrefixRefusal();

// template:end signIn
// HSTS comes from the security headers above (outside Development), so there is no UseHsts here.
if (!app.Environment.IsDevelopment())
{
    app.UseExceptionHandler("/Error", createScopeForErrors: true);
}

// template:begin requestCulture
// Set CurrentUICulture from the culture cookie / Accept-Language so SSR prerender uses the right locale.
// The helper accepts the Development-only pseudo locale (ADR-027 section 8) under the same condition as
// the /culture/set endpoint below, so the CultureSwitcher's pseudo entry never silently no-ops.
app.UseCommonRequestLocalization();

// template:end requestCulture
app.UseHttpsRedirection();
// template:begin signIn
app.UseSignIn();
// template:end signIn
app.UseAntiforgery();
app.MapStaticAssets();
app.MapDefaultEndpoints();
// template:begin signIn
app.MapSignIn();
// template:end signIn

// /service-worker.js at the site root: the installable web app's offline page (MMCA.Common ADR-136).
app.MapCommonServiceWorker();

// template:begin spanish
// Culture switch endpoint (ADR-027): writes the standard ASP.NET culture cookie and reloads. The
// helper maps it AllowAnonymous (SEC-Common-16), so it stays public the day this host gains an
// authenticated surface. httpOnly: true because this is a Server-only host with no WebAssembly
// client to read the cookie; a host that serves WASM keeps the parameterless overload.
app.MapCultureEndpoint(httpOnly: true);

// template:end spanish
app.MapRazorComponents<App>()
    .AddInteractiveServerRenderMode()
    // The shared SSR /Error page (MMCA.Common.UI.Web): UseExceptionHandler("/Error") above re-executes
    // to that route, which this host does not define itself.
    .AddAdditionalAssemblies(typeof(MMCA.Common.UI.Web._Imports).Assembly)
    // HEAD on a page a GET renders (an uptime probe, link checker or crawler) gets its status, not a 404.
    .AllowHead();

await app.RunAsync();
