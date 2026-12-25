// Aspire AppHost for the MMCA.Helpdesk monolith: one database, the Web API host, and the Blazor UI
// host. With a single data source the logical and physical names collapse onto one database, so the
// app behaves as a classic single-DB monolith. The extraction phase (Building by Hand, Phase 8)
// adds per-service databases, a broker, a gateway, and JWKS discovery here.
using MMCA.Common.Aspire.Hosting;

var builder = DistributedApplication.CreateBuilder(args);

// template:begin sqlserver
// A SQL Server container plus its databases. WithSQLServerDataSource injects only the routing key
// (DataSources__Tickets__SQLServerConnectionString), so the web resource below also overrides the
// top-level ConnectionStrings__SQLServerConnectionString with the same value. Without that, the
// appsettings.json localhost value survives: the readiness check and the Default source (the
// framework's own tables) would target a SQL Server on the workstation instead of this container,
// and web would never report healthy. Equal values are what make the two names collapse.
var sql = builder.AddSqlServer("sql")
    .WithLifetime(ContainerLifetime.Persistent);

var helpdeskDb = sql.AddDatabase("helpdesk", "Helpdesk");

// template:begin tenancy
// Multi-tenancy demo (MMCA.Common v1.150.0). Two tenants show the two isolation modes the framework
// supports at once: "acme" is any tenant WITHOUT an override and shares the pooled database above
// (shared schema, rows separated by the TenantId query filter), while "globex" is routed onto its own
// database by the per-tenant DataSources override below. The override is keyed by PHYSICAL source
// name, and the seed's single "Tickets" logical source collapses onto Default, so the key is "Default".
// The web host migrates this database on startup like any other tenant target.
var globexDb = sql.AddDatabase("helpdesk-globex", "Helpdesk_Globex");

// template:end tenancy
// template:begin signIn
// The Identity module owns its own database (the accounts and their refresh sessions); the web host
// migrates it at startup from its own migrations project.
var identityDb = sql.AddDatabase("helpdesk-identity", "Helpdesk_Identity");

// template:end signIn
// template:begin broker
// The message broker, started at every start: RabbitMQ (a persistent container, so it survives an
// AppHost restart), or the Azure Service Bus emulator, the transport a deployment runs, when the
// HELPDESK_BROKER environment variable reads servicebus. The emulator keeps its state in the SQL
// Server above. The selector returns the attach delegate the web resource takes below.
var broker = builder.AddSelectedBroker("HELPDESK_BROKER", sql);

// template:end broker
// The web host waits for the SQL server and for its databases: WithSQLServerDataSource adds a wait
// on the database resource, which Aspire creates as soon as the server accepts connections. The
// host's EF Migrate then creates the tables in it, so nothing here waits on the app itself.
var web = builder.AddDotnetProject("web", "../../Hosts/MMCA.Helpdesk.Web/MMCA.Helpdesk.Web.csproj")
    .WithSQLServerDataSource(helpdeskDb, "Tickets")
    // template:begin signIn
    .WithSQLServerDataSource(identityDb, "Identity")
    // template:end signIn
    .WithEnvironment("ConnectionStrings__SQLServerConnectionString", helpdeskDb.Resource.ConnectionStringExpression)
    // template:begin tenancy
    .WithEnvironment(
        "Tenancy__Tenants__globex__DataSources__Default__SQLServerConnectionString",
        globexDb.Resource.ConnectionStringExpression)
    // template:end tenancy
    .WaitFor(sql)
    // template:begin broker
    // The selected broker: sets MessageBus__Provider and the connection the host reads, and holds the
    // host back until the broker is up. Every broker topic is prefixed with Application__Namespace, and
    // a broker host refuses to start without it.
    .WithSelectedBroker(broker)
    .WithEnvironment("Application__Namespace", "helpdesk")
    // template:end broker
    // Declares the readiness probe as this resource's health check, which is what makes a downstream
    // WaitFor(web) mean "wait until the API is HEALTHY" instead of "wait until its process started".
    // MapDefaultEndpoints() serves /health/ready from the same MMCA.Common.Aspire pipeline the Azure
    // Container Apps readiness probe uses, so local orchestration and the deployed probe gate on the
    // same signal: the required SQL check passing (optional dependencies deliberately do not gate it).
    .WithHttpHealthCheck("/health/ready")
    .WithExternalHttpEndpoints();

// template:end sqlserver
// template:begin tenancySwap
// Origin signing (MMCA.Common 1.343.0). Every outbox and internal-command row the web host drains
// carries the user, roles, permissions and tenant of the request that wrote it, and the host restores
// them before the handler runs. Signing those rows means a row written straight into the table cannot
// run as a user or tenant it picked. The key is a generated secret parameter (64 letters and digits)
// template:end tenancySwap
// persisted to this AppHost's user secrets, so it survives restarts and never sits in source; a
// deployment brings its own key from its secret store (the settings are in MMCA.Common's UPGRADING.md,
// 1.343.0). Enforce refuses an unsigned or altered origin from EnforceAfterUtc on: rows written before that instant, by a build
// without the key, still run until then.
var originSigningKey = builder.AddParameter(
    "origin-signing-key",
    new GenerateParameterDefault { MinLength = 64, Special = false },
    secret: true,
    persist: true);

web
    .WithEnvironment("MessageBus__OriginSigning__Keys__local", originSigningKey)
    .WithEnvironment("MessageBus__OriginSigning__CurrentKeyId", "local")
    .WithEnvironment("MessageBus__OriginSigning__Mode", "Enforce")
    .WithEnvironment("MessageBus__OriginSigning__EnforceAfterUtc", "2026-12-12T18:00:00Z");

// Per-visitor anonymous metering (MMCA.Common 1.344.0). The API meters anonymous requests per client
// address, and the UI host calls it server-side from one address for every visitor it serves. One
// shared secret lets the API tell that host apart from any other sender: the UI presents it on its
// API calls (GatewayRateLimiting__TrustedCallerSecret) beside each visitor's forwarded address, and
// the API, given the same value (RateLimiting__TrustedCallerSecret), counts those calls per visitor
// instead of in one shared window. Generated and persisted like the signing key above, so it never
// sits in source; a deployment gives both hosts the same value from its secret store.
var trustedCallerSecret = builder.AddParameter(
    "trusted-caller-secret",
    new GenerateParameterDefault { MinLength = 64, Special = false },
    secret: true,
    persist: true);

web.WithEnvironment("RateLimiting__TrustedCallerSecret", trustedCallerSecret);

// template:begin signIn
// Sign-in (the Identity module). The web host issues its own HS256 access tokens, signed with a
// generated secret: 64 letters and digits, a multiple of four characters as a base64 key needs,
// persisted to this AppHost's user secrets so a restart keeps every session valid. The first
// administrator is seeded at startup with a second generated secret as their
// password; read it from the AppHost's parameters in the dashboard to sign in. A deployment brings
// both from its secret store (RS256 keys instead of the shared secret), never from this file. The
// administrator's email and name are no secrets: they come from this AppHost's own configuration
// (FirstAdministrator:Email and FirstAdministrator:Name, set in its user secrets), with an example
// value for a developer who set none.
var jwtSigningKey = builder.AddParameter(
    "jwt-signing-key",
    new GenerateParameterDefault { MinLength = 64, Special = false },
    secret: true,
    persist: true);
var firstAdministratorPassword = builder.AddParameter(
    "first-administrator-password",
    new GenerateParameterDefault { MinLength = 24, MinUpper = 2, MinLower = 2, MinNumeric = 2, MinSpecial = 2 },
    secret: true,
    persist: true);

web
    .WithEnvironment("Jwt__SigningAlgorithm", "HS256")
    .WithEnvironment("Jwt__SecretForKey", jwtSigningKey)
// template:end signIn
// template:begin signInTenancySwap
    .WithEnvironment("FirstAdministrator__Email", builder.Configuration["FirstAdministrator:Email"] ?? "admin@acme.example")
    .WithEnvironment("FirstAdministrator__Name", builder.Configuration["FirstAdministrator:Name"] ?? "Acme Administrator")
    .WithEnvironment("FirstAdministrator__Tenant", "acme")
// template:end signInTenancySwap
// template:begin signIn
    .WithEnvironment("FirstAdministrator__Password", firstAdministratorPassword);

// template:end signIn
// Blazor Server UI. Calls the API server-side via service discovery ("web"); WithReference injects
// the endpoint the UI's typed HttpClient resolves. WaitFor(web) holds the UI back until the API's
// health check above reports healthy, so the first page render cannot race a host that is still
// migrating the database.
builder.AddDotnetProject("ui", "../../Hosts/UI/MMCA.Helpdesk.UI.Web/MMCA.Helpdesk.UI.Web.csproj")
    .WithReference(web)
    .WaitFor(web)
    .WithEnvironment("GatewayRateLimiting__TrustedCallerSecret", trustedCallerSecret)
    .WithExternalHttpEndpoints();

await builder.Build().RunAsync();
