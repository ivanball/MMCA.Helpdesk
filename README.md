# MMCA.Helpdesk

A minimal, runnable **reference application** built on the
[MMCA.Common](https://github.com/ivanball/MMCA.Common) framework (.NET 10, DDD + Clean Architecture +
CQRS). It is the worked companion to the two adoption paths: the six-step
[Getting Started](https://ivanball.github.io/docs/guides/common-GETTING-STARTED.html), which scaffolds
a solution from this tree with `dotnet new mmca-app`, and
[Building by Hand](https://ivanball.github.io/docs/guides/common-BUILD-BY-HAND.html), whose every phase
maps to real code here. It is built **monolith-first** (the framework's "build the monolith now,
extract a service later" path).

**New here? Start with this repository.** It is the fastest way to see the framework work end to end:
one module, five layers, one command to run.

**Starting your own app?** Do not copy this repo by hand. It is also the source of the
`MMCA.Templates` `dotnet new` pack, so you can scaffold the same structure under your own names:

```bash
dotnet new install MMCA.Templates
dotnet new mmca-app -n Contoso.Support --module Orders --aggregate Order
```

That is a green build, passing architecture-fitness tests, and a migration-ready solution in
seconds. [Getting Started](https://ivanball.github.io/docs/guides/common-GETTING-STARTED.html) walks
that from nothing to a running app in six steps;
[Templates](https://ivanball.github.io/docs/guides/common-TEMPLATES.html) documents all four
templates and every parameter; and `build/templates/README.md` covers how the pack is built from
this tree.

`--database` picks the relational engine: `sqlserver` (the default, and the shape this repository
itself is checked out as), `sqlite` for a single file with no server, and `postgresql` (ADR-113) for
the other server engine. The PostgreSQL shape is the same application code with a different
configuration base and connection string: entity configurations inherit
`EntityTypeConfigurationPostgreSQL`, the migrations project is `<App>.Migrations.PostgreSQL.<Module>`
against `Npgsql.EntityFrameworkCore.PostgreSQL`, and the AppHost declares a Postgres container. It is
a template-only path, because one checkout cannot carry two engines at once. The advisory
`PostgreSQL canary` job in CI is what keeps it honest: it generates that shape, builds and tests it
in package mode, then applies its first migration to a real `postgres:17` server, which is the only
place the SQL the framework emits (partial-index predicates, the soft-delete filter, UTC timestamps)
is actually executed.

- The framework: <https://github.com/ivanball/MMCA.Common> (`dotnet add package MMCA.Common.API`)
- Full documentation, ADRs, and scorecards: <https://ivanball.github.io/docs/>
- Long-form articles on the patterns used here: <https://ivanball.github.io/writing.html>

The domain is a small support-ticket app: a `Ticket` aggregate with `TicketComment` children, opened
through a factory that returns `Result<T>`, mutated through guarded methods that raise domain events,
persisted with soft-delete + audit fields, and exposed through a REST controller.

## Layout

```
Source/
  Modules/Tickets/                         the one business module, five layers
    MMCA.Helpdesk.Tickets.Shared           DTOs, requests, identifier aliases, integration event
    MMCA.Helpdesk.Tickets.Domain           Ticket aggregate, TicketComment, invariants, domain events
    MMCA.Helpdesk.Tickets.Application       create/add-comment use cases, validators, Mapperly mappers, DI
    MMCA.Helpdesk.Tickets.Infrastructure    EF Core entity configurations, DI
    MMCA.Helpdesk.Tickets.API               TicketsController, the IModule, DI
  Hosts/MMCA.Helpdesk.Web                   the monolith API host (the fixed DI sequence + ModuleLoader)
  Hosts/UI/MMCA.Helpdesk.UI.Web             Blazor Server + MudBlazor front end (calls the API server-side)
  Hosting/MMCA.Helpdesk.AppHost             Aspire orchestrator (SQL + a broker + the API host + the UI)
  Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets   per-DB EF migrations + design-time factory
Tests/
  Modules/Tickets/...Domain.Tests           xUnit v3 domain tests
  Architecture/...Architecture.Tests        IArchitectureMap + the shared fitness-function rules
```

## Build, test, run

This scaffold defaults to **local-source mode**: `local.props` sets `UseLocalMMCA=true` and points at
`../MMCA.Common/Source`, so it builds against the framework source when you have both repositories
checked out side by side. To consume the published packages instead, delete `local.props`: the
`MMCA.Common.*` packages are on nuget.org, so no extra feed and no token are needed
(see [Building by Hand](https://ivanball.github.io/docs/guides/common-BUILD-BY-HAND.html), Phase 1).

```bash
# Build everything (warning-free under the five analyzers + TreatWarningsAsErrors)
dotnet build MMCA.Helpdesk.slnx

# Run the unit + architecture tests (no database needed)
dotnet test --solution MMCA.Helpdesk.slnx

# Add / update the EF migration (the design-time factory never opens a DB connection)
dotnet ef migrations add <Name> \
  --project Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets \
  --startup-project Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets \
  --context SQLServerDbContext

# Run the app (interactive terminal only: the Aspire AppHost stalls if launched headless)
dotnet run --project Source/Hosting/MMCA.Helpdesk.AppHost
```

When running, the Aspire dashboard lists four resources: `sql`, the message broker (`rabbitmq`, or the
Azure Service Bus emulator `servicebus` when `HELPDESK_BROKER=servicebus`), `web` (the API), and `ui`
(the Blazor front end). Integration events travel through the broker, with the outbox on; the API
host's settings name no broker, so the tests and a host started on its own stay in-process. Open the **`ui`** endpoint to browse tickets and open new ones in the browser; the UI is a
**Blazor Server + MudBlazor** app that calls the API server-side via Aspire service discovery (no CORS),
sending the signed-in person's access token as the bearer. The `web` API itself exposes `GET/POST /Tickets`, `/health`, and `/alive` (there is
no page at `/` on the API host, so opening the API root returns 404 by design).

The API host is its own **token issuer**: the Identity module (`Source/Modules/Identity/`, in an
`Identity` database of its own) signs people in, `TicketsController` is `[Authorize]`, and every page
of the UI requires a signed-in visitor. The AppHost seeds a first administrator of the `acme` tenant,
`admin@acme.example`, whose generated password is the `first-administrator-password` parameter in the
dashboard; the local token signing key is generated the same way and kept in the AppHost's user
secrets. To validate an extracted issuer's RS256 tokens over JWKS instead (see
[Building by Hand](https://ivanball.github.io/docs/guides/common-BUILD-BY-HAND.html), Phase 8), set both
`Authentication:JwtBearer:Authority` and `Jwt:Audience` (the audience has no default, so a host with an
authority and no audience refuses to start). This is the `--sign-in` shape of `dotnet new mmca-app`;
without that option the generated app ships the anonymous shape instead.

The first administrator's email and name are example values. To sign in under your own, set them in the
AppHost's user secrets:

```bash
dotnet user-secrets set "FirstAdministrator:Email" "you@example.com" --project Source/Hosting/MMCA.Helpdesk.AppHost
dotnet user-secrets set "FirstAdministrator:Name" "Your Name" --project Source/Hosting/MMCA.Helpdesk.AppHost
```

Set them before the first run: the administrator is created only while there is none, and the `sql`
container keeps its data between runs, so a later change does not reach an account that exists.

The app also demonstrates **live messages**. The API host serves the framework's SignalR notification
hub (`AddPushNotifications` and `MapNotificationHub`, switched on by `PushNotifications:Enabled`), and
the UI renders the framework's `NotificationListener` for a signed-in person, which turns each message
into a toast. The worked example is `NotifyRequesterOfStatusChangeHandler` in the Tickets application
project: when the status of a ticket changes, its requester is sent one message naming the ticket and
its new status. The hub requires a signed-in caller and stays behind the tenant gate, which resolves a
connection's tenant from the `tenant_id` claim in its token.

## Multi-tenancy demo

This seed is also the framework's runnable **multi-tenancy** reference, so it ships the feature turned
on (the production apps deliberately do not). `Ticket` and `TicketComment` implement `ITenantEntity`,
which is the entire domain-side change: the framework adds the `TenantId` column and composes a tenant
query filter with the existing soft-delete one. Two tenants are configured because there are two
isolation modes to show:

| Tenant | Isolation | Where its rows live |
|---|---|---|
| `acme` | shared schema, tenant query filter | the pooled `Helpdesk` database |
| `globex` | database per tenant | its own `Helpdesk_Globex` database, via a per-tenant `DataSources` override the AppHost injects |

The tenant is resolved from a `tenant_id` claim first, then the `X-Tenant-Id` header, so the same call
against two headers reaches two different databases:

```bash
curl -H "X-Tenant-Id: acme"   https://localhost:<port>/Tickets
curl -H "X-Tenant-Id: globex" https://localhost:<port>/Tickets
```

The Blazor UI sends the header on every server-side call, naming the tenant from the address the
visitor used (`BrowserHostTenants:Hosts`, a list of host name and tenant pairs). Locally
`https://localhost:<port>` is `acme` and `https://globex.localhost:<port>` is `globex`, so both tenants
can be browsed side by side; an address the list does not name reaches no tenant at all. `Tenancy:RequireTenant` keeps the framework's fail-closed default, so a call
with no tenant is answered 400 (health probes excepted), and `Tenancy:TrustTenantHeader` is `true`
because the only caller is that server-side UI. An app with a real issuer resolves the tenant from
the signed claim and drops the header and the trust flag. Alongside tenancy, the seed turns on the framework's
**audit trail** (field-level history for `Ticket`) and the **job scheduler** that runs its retention
job, and every entity controller now also serves `GET /Tickets/export` as RFC 4180 CSV.

## Before you deploy

This repository ships no deployment, but an app built from it that does needs what the local run
supplies for it:

- **An origin signing key.** Every outbox and internal-command row carries the user, permissions and
  tenant of the request that wrote it, and the API host restores them before the handler runs. The
  AppHost generates a key (the `origin-signing-key` parameter, kept in its user secrets) and hands it
  to the API host, so a local run signs every row. A deployed API host takes the key from the secret
  store it already reads (Key Vault, Secrets Manager), never from `appsettings.json` or source:
  `MessageBus__OriginSigning__Keys__<id>` (at least 32 random characters, one key per environment),
  `MessageBus__OriginSigning__CurrentKeyId=<id>`, `MessageBus__OriginSigning__Mode=Enforce`, and
  `MessageBus__OriginSigning__EnforceAfterUtc` as a fixed UTC instant 24 to 48 hours after the first
  deployment that carries the key (a literal, so a later deployment does not reopen the window).
  Every host that shares the database or a broker gets the same key set. Without a key the host signs
  and checks nothing and logs one startup Warning outside Development. Rotation and the metrics to
  watch: MMCA.Common `UPGRADING.md`, 1.343.0.
- **A persisted DataProtection key ring.** Webhook signing secrets are protected under the host's
  key ring, and on the process-default ring a restart, a redeploy or a second replica leaves them
  unreadable. Persist the ring (`AddAzureDataProtection`, `AddAwsDataProtection` or
  `AddGoogleCloudDataProtection` from the vendor adapter, or the host's own `PersistKeysTo...`); until
  then the host logs one startup Warning outside Development.
- **A trusted-caller secret, and a decision on the anonymous rate limit.** The API host meters
  anonymous requests per client address (`RateLimiting:AnonymousPermitLimit`, 300 a minute). The
  Blazor UI host calls the API server-side from its own address, forwarding each visitor's address
  and presenting a shared secret, which the AppHost generates (the `trusted-caller-secret` parameter)
  and hands to both hosts. A deployment gives both the same value from its secret store:
  `RateLimiting__TrustedCallerSecret` on the API host and `GatewayRateLimiting__TrustedCallerSecret`
  on the UI host. Without it every visitor the UI host serves shares one window. Behind a gateway
  that meters visitors at the edge, set `RateLimiting__AnonymousPermitLimit=0` on the API instead.

## Status

Build-verified here:

- `dotnet build MMCA.Helpdesk.slnx` -> 0 warnings, 0 errors.
- `dotnet test --solution` -> 91 passing (domain + application + architecture-fitness), no database needed.
- `dotnet ef migrations add InitialCreate` -> generates `Tickets`, `TicketComments`, and the per-DB
  `OutboxMessages` table with audit, soft-delete, and concurrency columns. The follow-up migration adds
  the `TenantId` columns plus the framework's `AuditTrailEntries` and `ScheduledJobs` tables.

End-to-end run (POST/GET against SQL, and the Phase 8 extraction into a Tickets service behind a
gateway) needs a reachable SQL Server, and is described step by step in
[Building by Hand](https://ivanball.github.io/docs/guides/common-BUILD-BY-HAND.html). The
monolith-to-service change is **host-only**:
the Tickets Domain/Application/Shared/Infrastructure/API code does not change.
