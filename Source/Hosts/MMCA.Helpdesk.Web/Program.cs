using MMCA.Common.API;
using MMCA.Common.API.Authorization;
using MMCA.Common.API.Startup;
using MMCA.Common.API.Startup.Auth;
using MMCA.Common.Application;
using MMCA.Common.Application.Modules;
using MMCA.Common.Aspire;
using MMCA.Common.Azure;
using MMCA.Common.Infrastructure;
using MMCA.Common.Infrastructure.Webhooks;
// template:begin signIn
using MMCA.Helpdesk.Identity.API;
using MMCA.Helpdesk.Identity.Shared.Users;
// template:end signIn
using MMCA.Helpdesk.Tickets.API;
using MMCA.Helpdesk.Tickets.API.Resources;

var builder = WebApplication.CreateBuilder(args);

// Azure wiring (MMCA.Common.Azure). Each of the three calls does nothing until its own setting is
// present, so a local run is unchanged; a deployment to Azure sets them (the SQL Server scaffold's
// infra/main.bicep sets the last two). The package also carries the SqlClient Entra provider that a
// connection string with Authentication=Active Directory Managed Identity needs, with no call at all.
//   AddAzureKeyVaultConfiguration  KeyVault:Uri layers the vault over configuration. First, so every
//       registration below reads the merged result.
//   AddAzureMonitorExporter        APPLICATIONINSIGHTS_CONNECTION_STRING exports telemetry. After
//       AddServiceDefaults, whose filter processors have to run before the exporter.
//   AddAzureDataProtection         DataProtection:BlobStorageUri persists the key ring the webhook
//       secrets are protected under, so a restart or a second replica can still read them.
builder.AddAzureKeyVaultConfiguration();

// OpenTelemetry, health checks, service discovery, and HTTP resilience (MMCA.Common.Aspire).
builder.AddServiceDefaults();
builder.AddAzureMonitorExporter();
builder.AddAzureDataProtection();

var services = builder.Services;

// Module host (MMCA.Common.API): binds ApplicationSettings (validated on start) and the Modules
// section, builds the ModuleLoader and registers it as a singleton. It does NOT run discovery: that
// happens inside the application pipeline below, through moduleHost.RegisterModules. The host names
// the module assemblies discovery scans, one marker type per module. Naming them is what makes
// discovery deterministic: a referenced assembly no code path has touched yet is not loaded, so it
// would be silently absent from any ambient scan. build/add-module.ps1 appends new modules here.
using var loggerFactory = LoggerFactory.Create(logging => logging.AddConsole());
var moduleHost = builder.AddModuleHost(
    [
        typeof(TicketsModule).Assembly,
        // template:begin signIn
        typeof(IdentityModule).Assembly,
        // template:end signIn
    ],
    loggerFactory.CreateLogger<ModuleLoader>());

// The database is REQUIRED: a host that cannot resolve its own connection string fails fast at
// startup rather than reporting healthy and taking traffic it cannot serve. Redis/RabbitMQ checks
// come along when configured but are tagged "optional" upstream, so they report on /health WITHOUT
// gating /health/ready: a dependency the app degrades gracefully without must never pull every
// replica from rotation.
builder.AddInfrastructureHealthChecks(requireDatabase: true);

services.AddCommonCors(builder.Configuration);
services.AddCommonApiVersioning();
// Bound to the RateLimiting section, so the anonymous window (MMCA.Common 1.343.0) is stated in
// appsettings.json rather than left to a default: see the note on RateLimiting:AnonymousPermitLimit
// there for why it is on and what it means for the UI host's calls.
services.AddCommonRateLimiting(builder.Configuration);
services.AddOutputCache(options => options.AddBasePolicy(policy => policy.NoCache()));
services.AddCommonResponseCompression();

// template:begin signInSwap
// Authentication. By default this host is its own token issuer: the Identity module signs people in
// (AuthController) and the framework's TokenService signs the access token with the Jwt section's
// key, so the same host validates it in-process (AddCommonAuthentication in the else branch). When
// sign-in moves to an extracted Identity service (Building by Hand, Phase 8), setting
// Authentication:JwtBearer:Authority switches this host to validating that issuer's RS256 tokens
// against its JWKS instead.
// Setting the authority takes a second key: Jwt:Audience, the audience the issuer stamps on its
// tokens. It has no default (ADR-004): a host with an authority and no audience fails at startup
// rather than validating against a value nobody configured.
// Passing the configuration and the environment lets the framework resolve RequireHttpsMetadata
// secure-by-default: HTTPS metadata is required everywhere except Development, and an authority that
// can only be reached over cleartext (an in-cluster internal ingress) opts out per environment with
// Authentication:JwtBearer:RequireHttpsMetadata = false, which logs one startup warning.
var jwtAuthority = builder.Configuration["Authentication:JwtBearer:Authority"];
if (!string.IsNullOrWhiteSpace(jwtAuthority))
{
    services.AddForwardedJwtBearer(
        authority: jwtAuthority,
        audience: JwtAudience.RequireConfigured(builder.Configuration[JwtAudience.ConfigKey]),
        configuration: builder.Configuration,
        environment: builder.Environment);
}
else
{
    // Binds and validates the Jwt section on start (Issuer and Audience ship in appsettings.json; the
    // signing key never does: a local run gets a generated HS256 secret from the AppHost, a deployment
    // sets Jwt__SigningAlgorithm plus Jwt__RsaPrivateKeyPem and Jwt__RsaPublicKeyPem from its secret
    // store). It also registers the framework's authorization policies (SEC-Common-16), whose fallback
    // makes an endpoint that declares no authorization metadata require a signed-in caller. The
    // session store and login protection come with AddInfrastructure below (RefreshSessions and
    // LoginProtection sections).
    services.AddCommonAuthentication(builder.Configuration);
}

// The role-to-permission grants the [HasPermission] gates read: an Administrator reads the audit
// history and manages the webhooks. The TokenService bakes the signed-in role's permissions into the
// access token as claims.
services.AddPermissions(IdentityPermissions.Grant);

// template:end signInSwap
services.AddCommonExceptionHandlers();

services.AddInfrastructure(builder.Configuration);

// Strongly typed identifiers (ADR-115): one assembly per module Shared project; build/add-module.ps1
// appends new modules here.
System.Reflection.Assembly[] identifierAssemblies =
[
    typeof(MMCA.Helpdesk.Tickets.Shared.Tickets.TicketDTO).Assembly,
];
services.AddStronglyTypedIds(identifierAssemblies);

// Enterprise capability opt-ins. Each one is inert until the matching configuration section turns it
// on, and each is a single call on top of AddInfrastructure:
//   AddAuditTrail      field-level change history for IAuditedEntity aggregates (Ticket), written in
//                      the same transaction as the data, plus the audit-trail-cleanup retention job.
//   AddScheduledJobs   the cron runner over the ScheduledJobs table in the Default source. It is what
//                      actually RUNS the retention job AddAuditTrail registers, so the two travel
//                      together here.
// template:begin tenancy
//   AddMultiTenancy    binds and validates the Tenancy section. The resolution middleware is already
//                      part of UseCommonMiddlewarePipeline(), so there is no second call to make.
// template:end tenancy
//   AddWebhooks        outbound webhooks (Webhooks section): the subscription table in the Default
//                      source, the signed delivery client and the dedicated delivery lane. Two more
//                      pieces complete it: pipeline.AddWebhookDelivery() below registers the decorated
//                      delivery handler, and each module names the integration events it publishes
//                      with AddWebhookEvent (the Tickets module publishes ticket.opened). Deliveries are
//                      internal commands, so InternalCommands:Enabled stays on, and Webhooks:Enabled
//                      must be the same on every replica.
services.AddAuditTrail(builder.Configuration);
services.AddScheduledJobs(builder.Configuration);
// template:begin tenancy
services.AddMultiTenancy(builder.Configuration);
// template:end tenancy
services.AddWebhooks(builder.Configuration);

// template:begin notifications
// Live messages: the SignalR notification hub and the push sender that replaces the null one
// AddInfrastructure registers, so it has to come after that call to be the one resolved.
// template:begin notificationsExample
// The Tickets module's NotifyRequesterOfStatusChangeHandler sends through it.
// template:end notificationsExample
// PushNotifications:Enabled (appsettings.json) maps the hub at its default path, /hubs/notifications,
// where the UI host's listener connects with the signed-in person's token.
// template:begin tenancy
// The hub stays behind the tenant gate: that token names its tenant (tenant_id), so a hub connection
// resolves one like any other call.
// template:end tenancy
services.AddPushNotifications(builder.Configuration);

// template:end notifications
services.AddAPI(moduleHost.ModulesSettings, builder.Configuration);

// Contribute the Tickets module's error-code translations to the edge localizer (ADR-027): domain
// error text (TicketInvariants codes like "Ticket.Closed") now returns localized ProblemDetails
// messages; request localization itself already runs inside UseCommonMiddlewarePipeline().
services.AddErrorResources<TicketsErrorResources>();

// Query caching is a host opt-in (ADR-026): GetTicketByIdQuery is IQueryCacheable and every ticket
// command is ICacheInvalidating, but the caching decorator pair is registered only for a host that
// asks for it. It is a flag the pipeline reads, so it must come BEFORE AddMmcaApplicationPipeline
// (after the seal it throws). Without it both markers are inert: nothing is cached or evicted.
services.AddQueryCaching();

// template:begin broker
// The Azure Service Bus transport (MMCA.Common.Azure), the one the deploy recipe selects. Registration
// only: AddBrokerMessaging below picks its transport by MessageBus:Provider WHILE it registers, so the
// adapter has to be registered before it. With RabbitMQ (the local stack's default broker) or with no
// provider at all it is registered and never used.
services.AddAzureServiceBusTransport();

// template:end broker
// Application pipeline (ADR-014). AddMmcaApplicationPipeline runs AddApplication() first, then each
// Register step below in order, then AddApplicationDecorators() LAST, and seals the collection.
// Decoration only wraps registrations that already exist, so a handler registered after the
// decorators would run with no feature gate, authorization, validation or transaction; with the
// pipeline sealed, that mistake throws at startup instead of shipping silently. Everything that can
// contribute or replace a command/query handler belongs inside; registrations that cannot
// (infrastructure, the opt-ins, API, error resources, health checks) stay outside, where their order
// relative to the decorators does not matter.
services.AddMmcaApplicationPipeline(pipeline => pipeline
    // Module discovery over the assemblies named at AddModuleHost above.
    .Register(moduleHost.RegisterModules)

    // template:begin brokerSwap
    // Integration events over a message broker. The provider and its connection arrive as
    // configuration only: the local stack's selected broker (RabbitMQ, or the Azure Service Bus
    // emulator) and the deploy recipe's Service Bus namespace. With no MessageBus:Provider (the
    // headless tests, the integration tier, a bare dotnet run) this call changes nothing and the
    // in-process bus stays. Over a broker the host receives only the events BrokerConsumers.Register
    // declares. It stays after discovery so its Replace calls still win over the loader's.
    .Register(s => s.AddBrokerMessaging(builder.Configuration, MMCA.Helpdesk.Web.Hosting.BrokerConsumers.Register))

    // template:end brokerSwap
    // The outbound webhook delivery handler (AddWebhooks above is its infrastructure half). Inside
    // the pipeline so the decorators wrap it like every other command handler.
    .AddWebhookDelivery());

services.AddModuleHealthChecks(moduleHost.ModuleLoader);

var app = builder.Build();

// Applies migrations / runs seeders per ApplicationSettings.DatabaseInitStrategy.
await app.Services.InitializeDatabaseAsync(moduleHost.ApplicationSettings, moduleHost.ModuleLoader);

app.MapDefaultEndpoints();
app.UseCommonMiddlewarePipeline();

// template:begin notifications
// The notification hub is an endpoint, so it is mapped after the middleware pipeline: a connection
// template:begin tenancySwap
// passes authentication and tenant resolution first. Maps nothing while PushNotifications:Enabled is off.
// template:end tenancySwap
app.MapNotificationHub();

// template:end notifications
await app.RunAsync();
