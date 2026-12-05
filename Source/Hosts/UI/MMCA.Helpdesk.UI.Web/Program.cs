using MMCA.Common.API.Startup;
using MMCA.Common.Aspire;
using MMCA.Common.Aspire.Security;
using MMCA.Common.UI;
using MMCA.Common.UI.Services.Culture;
using MMCA.Common.UI.Theme;
using MMCA.Common.UI.Web.Hardening;
using MMCA.Common.UI.Web.Hosting;
using MMCA.Common.UI.Web.Pwa;
using MMCA.Helpdesk.UI.Web.Components;
using MMCA.Helpdesk.UI.Web.Services;
using MudBlazor.Services;

var builder = WebApplication.CreateBuilder(args);

// OpenTelemetry, health checks, service discovery, and HTTP resilience (MMCA.Common.Aspire).
builder.AddServiceDefaults();

// Own-host UI hardening (ADR-088), called piece by piece because this host does not take the composed
// AddMmcaBlazorWebHost (that call also wires cookie sign-in, the same-origin API proxy and AddUIShared,
// none of which this issuer-less seed uses). Every piece reads its own configuration section and runs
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
// pages inject. AddUIShared would normally register them; this seed does not call it (see the
// ICultureApplier note below), so the facades are registered on their own over the Mud services above.
builder.Services.AddCommonUiFacades();

// Internationalization (ADR-027) + Day/Dark theme (ADR-028). The request-localization middleware and
// the /culture/set endpoint below come from the shared MMCA.Common.API helpers (reached through
// MMCA.Common.UI.Web), so the SupportedCultures allowlist and the Development-only pseudo locale are
// the framework's, not a local copy.
builder.Services.AddLocalization();
builder.Services.AddScoped<ThemeService>();

// CultureSwitcher delegates the actual switch to ICultureApplier, which AddUIShared would normally
// register; this seed does not call AddUIShared (it has no ApiSettings-backed APIClient pipeline), so
// the Blazor Web default is registered here. It navigates to the /culture/set endpoint mapped below.
builder.Services.AddScoped<ICultureApplier, EndpointCultureApplier>();

// Server-side typed client to the API. The base address ("https+http://web") comes from config so
// the service-discovery handler (from AddServiceDefaults) resolves the "web" API resource at runtime.
var apiBaseAddress = builder.Configuration["Api:BaseAddress"]
    ?? throw new InvalidOperationException("Api:BaseAddress is not configured.");
// Multi-tenancy demo: the API resolves the tenant from a claim first, then the X-Tenant-Id header.
// This client calls the API server-side and carries no user token, so it stamps the header from
// config. Point Api:TenantId at "globex" to browse the tenant whose rows live in their own database,
// with no other change anywhere in the UI. The setting is required: the API requires a tenant on
// every request (Tenancy:RequireTenant) and trusts this header only because this server-side client
// is the one that sets it, so a call without it would be refused rather than read anything.
var tenantId = builder.Configuration["Api:TenantId"];
if (string.IsNullOrWhiteSpace(tenantId))
{
    throw new InvalidOperationException("Api:TenantId is not configured. The API requires a tenant on every request.");
}

builder.Services.AddHttpClient<HelpdeskApiClient>(client =>
{
    client.BaseAddress = new Uri(apiBaseAddress);
    client.DefaultRequestHeaders.Add("X-Tenant-Id", tenantId);
});

var app = builder.Build();

// Forwarded headers FIRST: behind an ingress every request arrives from the proxy, and the rate
// limiter below keys on the client address, so without this every visitor would share the proxy's
// bucket. The security headers and HTTPS redirection read the forwarded scheme too.
app.UseCommonUiForwardedHeaders();
app.UseCommonSecurityHeaders();

// Ahead of the exception handler, so a throttled request answers 429 without rendering a page.
app.UseUiRateLimiting();

// HSTS comes from the security headers above (outside Development), so there is no UseHsts here.
if (!app.Environment.IsDevelopment())
{
    app.UseExceptionHandler("/Error", createScopeForErrors: true);
}

// Set CurrentUICulture from the culture cookie / Accept-Language so SSR prerender uses the right locale.
// The helper accepts the Development-only pseudo locale (ADR-027 section 8) under the same condition as
// the /culture/set endpoint below, so the CultureSwitcher's pseudo entry never silently no-ops.
app.UseCommonRequestLocalization();

app.UseHttpsRedirection();
app.UseAntiforgery();
app.MapStaticAssets();
app.MapDefaultEndpoints();

// /service-worker.js at the site root: the installable web app's offline page (MMCA.Common ADR-136).
app.MapCommonServiceWorker();

// Culture switch endpoint (ADR-027): writes the standard ASP.NET culture cookie and reloads. The
// helper maps it AllowAnonymous (SEC-Common-16), so it stays public the day this host gains an
// authenticated surface. httpOnly: true because this is a Server-only host with no WebAssembly
// client to read the cookie; a host that serves WASM keeps the parameterless overload.
app.MapCultureEndpoint(httpOnly: true);

app.MapRazorComponents<App>()
    .AddInteractiveServerRenderMode()
    // The shared SSR /Error page (MMCA.Common.UI.Web): UseExceptionHandler("/Error") above re-executes
    // to that route, which this host does not define itself.
    .AddAdditionalAssemblies(typeof(MMCA.Common.UI.Web._Imports).Assembly)
    // HEAD on a page a GET renders (an uptime probe, link checker or crawler) gets its status, not a 404.
    .AllowHead();

await app.RunAsync();
