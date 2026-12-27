# MMCA.Helpdesk

A modular monolith on the [MMCA.Common](https://www.nuget.org/packages?q=MMCA.Common) framework:
.NET 10, DDD, Clean Architecture, and CQRS, scaffolded with `dotnet new mmca-app`.

One business module (**Tickets**) is wired end to end through all five layers, behind a REST API
host and a Blazor Server + MudBlazor UI host, orchestrated by Aspire. The framework's promise is
that you build this monolith now and extract a module into its own service later, without a rewrite.

## Build, test, run

```bash
dotnet build MMCA.Helpdesk.slnx                 # warning-free: five analyzers at error severity
dotnet test  --solution MMCA.Helpdesk.slnx      # domain + application + architecture, NO database needed
dotnet run --project Source/Hosting/MMCA.Helpdesk.AppHost
```

Check your migrations before that third line runs for the first time: see the next section.

Run the AppHost from a **real, interactive terminal**. Launched from a background or headless shell
it stalls at control-plane init: no dashboard, no browser, and it looks like a hang.

The dashboard lists `web` (the API) and `ui` (Blazor), plus a `sql` container when the solution was
scaffolded against SQL Server (SQLite is an in-process file and has no resource of its own). Open
**`ui`** to use the app. The API serves `GET/POST /Tickets`, `/health`, and `/alive`; it has no page
at `/`, so the API root returns 404 by design.

<!-- template:begin signIn -->
### Signing in

This app signs people in (it was generated with `--sign-in`). The Identity module issues the API's
access tokens, every endpoint of the business modules requires a signed-in caller, and every page of
the UI host requires a signed-in visitor, who is sent to the sign-in page and brought back after it.
<!-- template:end signIn -->
<!-- template:begin signInTenancySwap -->
A visitor can also register an account in the tenant of the address they browse.

The AppHost seeds a first administrator of the `acme` tenant, `admin@acme.example`, with a generated
<!-- template:end signInTenancySwap -->
<!-- template:begin signIn -->
password: read the `first-administrator-password` parameter in the dashboard. That password and the
local token signing key are generated once and kept in the AppHost's user secrets, never in a file of
this solution. A deployment brings its own (`infra/DEPLOYMENT.md`, "Sign-in").

That email and the administrator's name are example values. To sign in under your own, set them in the
AppHost's user secrets:

```bash
dotnet user-secrets set "FirstAdministrator:Email" "you@example.com" --project Source/Hosting/MMCA.Helpdesk.AppHost
dotnet user-secrets set "FirstAdministrator:Name" "Your Name" --project Source/Hosting/MMCA.Helpdesk.AppHost
```

Set them before the first run: the administrator is created only while there is none, and the `sql`
container keeps its data between runs, so a later change does not reach an account that exists.

<!-- template:end signIn -->
<!-- template:begin notifications -->
### Live messages

This app pushes live messages to a signed-in person (it was generated with `--notifications`). The
API host serves the framework's SignalR hub (`AddPushNotifications`, and `MapNotificationHub` after
the middleware pipeline), and the UI host connects to it for a signed-in visitor only:
`MainLayout.razor` renders `NotificationListener`, which turns each message into a toast. A domain
event handler sends one through `IPushNotificationSender.SendToUserAsync` (`AGENTS.md` says how).
Under the AppHost the UI host reaches the API at the concrete endpoint the AppHost hands it rather
than through the service-discovery name, because a WebSocket client accepts only an http or https
address (`Hosting/ApiAddress.cs`). The deploy recipe runs the API app on one replica
(`infra/DEPLOYMENT.md`, "Live messages").
<!-- template:end notifications -->
<!-- template:begin notificationsExample -->
The worked example is `NotifyRequesterOfStatusChangeHandler` in the first module's Application
project: when the status of a row changes, the user who raised it gets one message naming the row and
its new status, and no other change sends anything.
<!-- template:end notificationsExample -->
<!-- template:begin notifications -->

<!-- template:end notifications -->
### Before the first run: your own first migration

Look inside `Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets/Migrations/`. If the only
file there is `.editorconfig`, this solution was scaffolded with a shape flag, with `--no-tenancy` or with `--database
sqlite`, and the sample migrations were deliberately dropped: they describe a schema you did not
ask for. Create your own **before** the first run:

```bash
dotnet ef migrations add InitialCreate \
  --project Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets \
  --startup-project Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets \
  --context SQLServerDbContext
```
<!-- template:begin signInNoTenancy -->

The Identity module's sample migrations were dropped for the same reason, so create its first
migration the same way:

```bash
dotnet ef migrations add InitialCreate \
  --project Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Identity \
  --startup-project Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Identity \
  --context SQLServerDbContext
```

<!-- template:end signInNoTenancy -->

This is required rather than tidy-up. The API host **migrates** its data sources at startup, it does
not create them outright, so a migrations assembly with nothing in it leaves you with an empty
database and a first request that fails on a missing table. Once the migration exists, every later
one applies the same way: add it and restart the host.

`dotnet ef` is a global tool rather than part of the SDK. Install it with `dotnet tool install
--global dotnet-ef` if the command is not found. The design-time factory in that project opens no
connection for `migrations add`, so this needs no running database.

To run a single test class or method, target the project and pass a Microsoft Testing Platform
filter after `--`. These solutions run on MTP, not VSTest:

```bash
dotnet test --project Tests/Modules/Tickets/MMCA.Helpdesk.Tickets.Domain.Tests/MMCA.Helpdesk.Tickets.Domain.Tests.csproj -- --filter-method "*Create_WithEmptyTitle*"
dotnet test --project Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/MMCA.Helpdesk.Architecture.Tests.csproj -- --filter-class "*ModuleIsolationTests*"
```

## Layout

```
MMCA.Helpdesk.slnx
Directory.Build.props        analyzers, language settings, the module identifier-alias links
Directory.Build.targets      the local-source PackageReference -> ProjectReference swap
Directory.Packages.props     Central Package Management: every version lives here
.editorconfig                drives the five analyzers
Source/
  Modules/Tickets/           Shared, Domain, Application, Infrastructure, API
  Hosts/MMCA.Helpdesk.Web    the monolith REST API host
  Hosts/UI/MMCA.Helpdesk.UI.Web   Blazor Server + MudBlazor
  Hosting/                   Aspire AppHost + one migrations project per (future) service database
Tests/
  Modules/Tickets/           domain + application tests
  Architecture/              the fitness functions, parameterized by HelpdeskArchitectureMap
```

## Things that are load-bearing and quiet about it

- **Every handler registration goes inside `AddMmcaApplicationPipeline(...)`** in
  `Source/Hosts/MMCA.Helpdesk.Web/Program.cs`. The call runs `AddApplication()`, then its `Register`
  steps (module discovery through `ModuleLoader`, then broker messaging), then
  `AddApplicationDecorators()` last, and seals the pipeline. Decorators wrap only handlers that
  already exist, so a handler registered after the call would run unwrapped; the seal makes that
  throw at startup instead. Non-handler registrations (`AddInfrastructure`, `AddAPI`,
  `AddModuleHealthChecks`, which follows the call) stay outside it.
- **`AddEntityCrud<...>()` never displaces a scanned handler**, in
  `Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Application/DependencyInjection.cs`. It registers the
  framework's create, update and delete handlers with `TryAdd`, the module's convention scan appends
  its own, and the container resolves the last registration, so a verb the module wrote itself stays
  its own whichever of the two calls runs first. The hazard is a hand registration made with
  `TryAdd` AFTER `AddEntityCrud`: the verb is taken by then, so it loses with no error. The same
  call also wires the validator bridge: it registers the `CommandRequestValidator` for the
  closed `UpdateEntityCommand` (the module scan's own bridge only sees commands declared in the module
  assembly, and that command is declared in MMCA.Common), again with `TryAdd`, so a scan-registered
  explicit validator still wins. Without that registration the `*UpdateRequestValidator` silently
  stops running. `TicketsCrudRegistrationTests` pins both.
- **On a server engine the API host waits for its database.** `WithSQLServerDataSource` (and its
  PostgreSQL peer) adds the wait, and Aspire creates the empty database as soon as the server is up;
  the host's EF `Migrate` then creates the tables. A SQLite solution waits on nothing, because there
  is no server to come up.
- **Every layer assembly must be registered in `HelpdeskArchitectureMap`.** Add a module or a layer
  and forget its `Module(...)` line, and the layering and isolation rules silently stop covering it.
- **The AppHost needs its `Properties/launchSettings.json`.** Without it the Aspire dashboard
  endpoints are never configured and F5 appears to hang.
- **The outbox ships switched off, because the bus is in-process.** An integration event is
  dispatched in the API process once the transaction commits, with no retry and no survival across
  a stop. `"MessageBus": { "EnableOutbox": true }` in the API host's settings turns the outbox on
  for an application that needs either (no migration: the table is part of the model either way). A broker
  transport turns it on by itself, so never write `false` there: it is refused at startup.
- **Every `MMCA.Common.*` version moves together.** There is no phased rollout and no per-package
  skew; `FrameworkVersionConsistencyTests` fails the build if a sweep is half finished.

## The one-time fixup the scaffold deliberately left to you

**Re-sort the using directives.** Renaming every namespace moved where your own usings sort
against `MMCA.Common.*` and the third-party ones, so `SA1210` starts as a suggestion (see the
scaffold delta at the bottom of `.editorconfig`). Sort them with:

```bash
dotnet format analyzers MMCA.Helpdesk.slnx --diagnostics SA1210 --severity info
```

Every `mmca-command` / `mmca-query` slice arrives with the same skew, so either re-run that after
scaffolding, or leave the delta in place until you have stopped scaffolding and then delete it.

The same delta relaxes `IDE0021` for a different reason: the aggregate's private constructor assigns
one property per optional axis, so turning several of them off can leave it with a single statement,
which the baseline would otherwise require you to write as an expression body. Fold it by hand, or
add your own second property, and delete that line too.

## Your integration-event wire contract is already frozen

`IntegrationEventContractTests` in
`Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/ArchitectureTests.cs` ships holding **your**
event, under the names you scaffolded with, and it passes on arrival. Integration events cross
service boundaries over the broker, so a renamed, removed, or retyped property breaks consumers in
another service; that test is what turns such a reshape into a failing build rather than a runtime
surprise in someone else's service.

It compares member lists as a set, so reordering two properties is free. Everything a consumer can
observe is not: a missing member, an extra member, a changed type, and any change to the set of
events itself. When you add an event or evolve one on purpose, version it (ADR-010), then update
`ExpectedContract` in the same commit. The failure lists each difference; to get the live contract
as ready-to-paste literals, set `MMCA_CONTRACT_SNAPSHOT_OUT` to a file path and re-run, and the test
writes them there (it still fails until `ExpectedContract` matches):

```bash
MMCA_CONTRACT_SNAPSHOT_OUT="$PWD/contract.txt" dotnet test --project Tests/Architecture/MMCA.Helpdesk.Architecture.Tests/MMCA.Helpdesk.Architecture.Tests.csproj \
  -- --filter-class "*IntegrationEventContract*"
```

## Adding to it

### A whole module: one command

```bash
pwsh build/add-module.ps1 -Name Billing -Aggregate Invoice
```

That scaffolds the module across all five layers, adds its test and migrations projects, and then
performs every wire-up `dotnet new` cannot reach: the solution entries, the host and
architecture-test project references, the identifier-alias link, the architecture-map lines, the
host's error-resource registration, the module's own Aspire database and its data-source routing,
the `appsettings.json` normalization that a second module needs, and the module's first EF
migration.

Run it from the solution root. It refuses to run anywhere else, and everything else about this
solution (its name, the module already here, its hosts and its test projects) it discovers at run
time, so nothing in it is wired to the names you scaffolded with. It accepts the same shape options
as the template it drives and passes them through, so **run it with `-?` for every option**.

Each edit is anchored on something the scaffold generated, and a missing anchor stops the run
printing the edit to make by hand instead: a half-wired solution is never the quiet outcome. A name
that is already under `Source/Modules` is refused before anything is generated, and any step that
was already done is skipped with a note, so a run that died part way can be fixed and rerun.

A module of which only the messages exist (its `.Shared` project, written because another module
already consumes them) is completed with `-KeepShared`: the rest is generated and every file that is
there stays as it is.

Two things it deliberately leaves to you: the Blazor UI pages (the scaffold's UI host still shows
only the first module), and the new module's page-level localization resources.

### The template on its own

Usable directly in a solution this scaffold did not generate. It prints the seven wire-ups it
cannot perform:

```bash
dotnet new mmca-module -n Billing --app MMCA.Helpdesk --aggregate Invoice
```

**A name that is a reserved word of C# in lower case does not compile** as the aggregate, its child or
its main text property (`Event`, `Case`, `Operator`), because the generated code uses the lower-case
form as a variable name. `build/add-module.ps1` refuses such a name; `dotnet new mmca-app` and
`dotnet new mmca-module` cannot check it, so take another one there (`EventEntry`).

### Shaping the sample module

Both `mmca-app` and `mmca-module` generate an aggregate with four optional axes, and five options
decide what you get. They are shape decisions, not toggles: the code for an axis you turn off is
never generated, so there is nothing to delete afterwards.

| Option | Effect |
|---|---|
| `--flat` | No child collection at all: no child entity, DTO, requests, mapper, EF configuration, Add/Edit/Remove slices, controller endpoints, or tests. Use it when the aggregate owns no growable children. |
| `--no-status` | No status axis: no status enum, no `ChangeStatus` slice, request, or endpoint, no `Status` property, no status invariant or tests. Use it when the aggregate has no lifecycle state. |
| `--no-description` | No long-text property: no `Description` property or invariant, no max-length constant, no DTO, request, or command field, no validator rule, no EF max-length configuration, no error-resource entries, no UI field, no tests. Use it when the aggregate's main text property is all the text it needs. |
| `--no-owner` | No owning-user property: no `RequesterUserId` property, no create-request field or validator rule, no member on the creation integration event, no EF index, no UI field or column, no tests. Use it when the aggregate is not owned by a single user, or until you add an Identity module to resolve one. |
| `--child <Name>` | Renames the child concept. `--aggregate Order --child Item` gives you an `OrderItem` entity, `AddItem` / `EditItem` / `RemoveItem` slices, and `/items` routes. Ignored under `--flat`. |

```bash
dotnet new mmca-app -n Contoso.Support --module Orders --aggregate Order --child Line
dotnet new mmca-app -n Contoso.Catalog --module Products --aggregate Product --flat --no-status --no-owner
dotnet new mmca-module -n Shipping --app MMCA.Helpdesk --aggregate Shipment --flat --no-status
```

### Shaping the solution

Three more `mmca-app` options decide the shape of the solution rather than of the module, and they
compose with each other and with everything above.

| Option | Effect |
|---|---|
<!-- template:begin tenancySwap -->
| `--database sqlserver\|sqlite\|postgresql` | The relational engine. `sqlite` gives you one file and no server: entity configurations inherit `EntityTypeConfigurationSqlite`, the migrations project is `<App>.Migrations.Sqlite.<Module>` against `Microsoft.EntityFrameworkCore.Sqlite`, the API host requires a database rather than SQL Server specifically, and tenancy stays on with one tenant, `acme` (a tenant with its own database needs a second, server-backed one). `postgresql` is the other server engine (ADR-113): entity configurations inherit `EntityTypeConfigurationPostgreSQL`, the migrations project is `<App>.Migrations.PostgreSQL.<Module>` against `Npgsql.EntityFrameworkCore.PostgreSQL`, the AppHost declares a Postgres container, and both tenants of the multi-tenancy demo are kept. Default `sqlserver`. |
<!-- template:end tenancySwap -->
| `--no-aspire` | No orchestration project: no AppHost, no `Aspire.Hosting.*` pins, and the UI host reaches the API at a fixed `https://localhost:60801` instead of through service discovery. Both hosts keep `AddServiceDefaults()` (OpenTelemetry, `/health` + `/alive`, resilience), so adding an AppHost later is additive rather than a rewrite. |
| `--no-tenancy` | An app without multi-tenancy: every caller the endpoints admit shares one set of rows. The API host leaves the multi-tenancy opt-in off, the aggregates and the Identity accounts carry no tenancy marker or column, the UI host forwards no tenancy header, and with `--sign-in` an email is unique across the whole app. No module migration ships, Identity's included: run the `dotnet ef migrations add` commands under Before the first run. `build/add-module.ps1` passes the option to every later module. Composes with every `--database`, with `--no-aspire` and with `--sign-in`. |

```bash
dotnet new mmca-app -n Contoso.Notes --module Notes --aggregate Note --database sqlite --no-aspire --flat
```

That is the smallest shape the template produces: two hosts, one module, one `notes.db` file, and
`dotnet run` on each host. Any `--database` other than `sqlserver` also drops the sample migrations
for the same reason the shape flags do (they are SQL Server DDL), so run
`dotnet ef migrations add InitialCreate`
against the project the scaffold generated, before the first run rather than after it (see Before
the first run above).

### What ships switched on

Six more `mmca-app` options decide what the app ships switched on. None of them changes the
module's shape, and they compose with everything above.

| Option | Effect |
|---|---|
| `--no-webhooks` | Outbound webhooks ship switched off: `Webhooks:Enabled` is `false` in every API host settings file, and the settings test pins it off instead of on. The wiring stays (`AddWebhooks`, the delivery step in the pipeline, the per-event registrations, the subscription controller, which answers 404 while the feature is off, and the subscription table the migrations create), so switching webhooks on later is a settings change in every environment at once, not a rebuild or a migration. |
| `--no-spanish` | An English-only app: no `*.es.resx` resources, no translation-completeness or Spanish accent test, no culture switcher in the layout, no culture endpoint, and no language-switching wiring in the UI host, which pins every request to the framework's default culture instead. Without this option the Spanish texts use the aggregate's name as you typed it (only a main property called Title, Name or Subject is translated), so read them once after generating. With it, everything stays localizable: the English resources and every `IStringLocalizer` use remain, so a second language is resource files plus that wiring. `build/add-module.ps1` sees that no Spanish resource is left and keeps every later module English-only too. |
<!-- template:begin tenancySwap -->
| `--integration-tests` | Adds `Tests/Integration/<App>.Integration.Tests`: the real API host booted in-process against a throwaway SQL Server database (`SqlServerIntegrationTestFixtureBase` and `IntegrationTestBase` from `MMCA.Common.Testing`), with a round-trip test of the first module's row (create, list, read, update under the current version, a stale version refused, delete) and one test proving that two tenants never see, change or remove each other's rows; with the worked example of `--notifications`, two more prove that an on-screen message reaches its person in their own tenant only. It sits in its own `<App>.Integration.slnx`, outside the main solution, so `dotnet test --solution <App>.slnx` still needs no database; `.github/workflows/integration.yml` runs every test project of that solution beside a SQL Server service container and keeps one report per project (when the tests need Redis, the file holds the service to switch on), and locally it uses LocalDB unless `<APP>_TEST_SQL_BASE` names a server. SQL Server scaffolds only: with another `--database` the option is ignored and `dotnet new` prints a note saying so. |
<!-- template:end tenancySwap -->
| `--sign-in` | People sign in. Adds the Identity module (accounts, roles and the token service, in an `Identity` database of its own), makes the API host its own token issuer, requires a signed-in caller on every endpoint of the business module and a signed-in visitor on every page, and seeds a first administrator. The local stack generates the token signing key and the administrator's password as AppHost parameters; the deploy recipe generates an RS256 key pair and reads the password from an environment secret (`infra/DEPLOYMENT.md`). `build/add-module.ps1` and `mmca-page --sign-in` keep later modules and pages signed in too. SQL Server with the AppHost only: with another `--database` or with `--no-aspire` the option is ignored and `dotnet new` prints a note saying so. |
| `--broker` | Integration events travel over a message broker. The local stack starts RabbitMQ at every start (or the Azure Service Bus emulator, which keeps its state in the AppHost's SQL Server, when the environment variable the AppHost names reads `servicebus`) and attaches it to the API host; the API host registers the Azure Service Bus transport and declares the events it consumes in one class of its `Hosting/` folder, which `build/add-module.ps1` keeps up to date for every later module; and the deploy recipe adds an Azure Service Bus namespace on the Standard tier, reached with Entra alone (`infra/DEPLOYMENT.md`). A broker turns the outbox on, so an event commits with its row and is retried until delivered. A host started without the AppHost or the recipe (the tests, a bare `dotnet run`) stays on the in-process bus. SQL Server with the AppHost only: with another `--database` or with `--no-aspire` the option is ignored and `dotnet new` prints a note saying so. |
| `--notifications` | A signed-in person gets on-screen messages pushed from the API as things happen. The API host serves the framework's hub and the UI host connects to it for a signed-in visitor only, turning each message into a toast; a domain event handler of a module sends one through the framework's sender. With a status and an owner on the sample module (neither `--no-status` nor `--no-owner`) it ships a worked example, which tells the user who raised a row when its status changes; without either, `AGENTS.md` says how to send one. The deploy recipe pins the API app to one replica. Implies `--sign-in`, because the hub admits only a signed-in person. SQL Server with the AppHost only: with another `--database` or with `--no-aspire` the option is ignored, `dotnet new` prints a note saying so, and no sign-in arrives through it. |

```bash
dotnet new mmca-app -n Contoso.Support --no-webhooks --no-spanish --integration-tests
dotnet build Contoso.Support.Integration.slnx
dotnet test --solution Contoso.Support.Integration.slnx    # needs a reachable SQL Server
```

Two things worth knowing. The plural forms are derived by a simple English pluralizer (`Line` ->
`Lines`, `Entry` -> `Entries`, `Box` -> `Boxes`), so an irregular noun needs one rename by hand. And
passing any of the four shape flags to `mmca-app` drops the sample migrations, because they describe
the full shape: run `dotnet ef migrations add InitialCreate` against the shape you actually asked
for, before the first run.

`mmca-module` prints the wire-ups it cannot perform for you (the solution entries, the host and
architecture-test project references, the identifier-alias link, the architecture-map lines, the
host's `AddErrorResources` call, and the module's own database: an AppHost database resource plus a
`DataSources` entry per module and an explicit `Outbox` source, with the top-level
migrations-assembly pin removed). Until they are done the module is invisible to the host and to the
fitness rules.

A single vertical slice, run from the module's `UseCases` folder:

```bash
cd Source/Modules/Tickets/MMCA.Helpdesk.Tickets.Application/Tickets/UseCases

dotnet new mmca-command -n ArchiveTicket --app MMCA.Helpdesk --module Tickets \
  --aggregate Ticket --domain-method Archive

dotnet new mmca-query -n GetTicketByNumber --app MMCA.Helpdesk --module Tickets \
  --aggregate Ticket
```

Handlers are convention-scanned, so there is no DI registration to add. Add the `--domain-method` to
your aggregate before the command slice compiles, and keep the query's `CacheKey` inside your
module's `*CacheKeys.Prefix`: the caching decorator matches reads to invalidating commands by string
prefix, so a key that drifts out of it goes stale silently.

The command slice arrives with a validator beside its command, asserting that the identifier it
carries is a real one. Keep it and grow its rules as the command grows a payload: the solution's
`CommandValidatorCoverageTests` fails any handled command that carries data and has no validator, so
deleting it turns your next test run red.

## Deploying to Azure

A SQL Server scaffold ships a deploy recipe: `infra/` (the Bicep, a one-time bootstrap script, and
`infra/DEPLOYMENT.md` with the steps in order) and `.github/workflows/deploy.yml`, which runs only
when started by hand. It puts both hosts on Azure Container Apps, with Azure SQL, Key Vault and the
key-ring storage behind private endpoints, no password anywhere and no stored cloud credential. A
SQLite or PostgreSQL scaffold ships none of it.

## Where to look next

- **[Getting started](https://ivanball.github.io/docs/guides/common-GETTING-STARTED.html)**: the
  six-step path from this solution to a running, migrated app.
- **[Building by hand](https://ivanball.github.io/docs/guides/common-BUILD-BY-HAND.html)**: what each
  generated file does and why, phase by phase.
- **[Template reference](https://ivanball.github.io/docs/guides/common-TEMPLATES.html)**: every
  parameter of all five templates.
- **[The ADRs](https://ivanball.github.io/docs/adr/README.html)**: the reasoning behind each pattern.
- **[__reference-app__](https://github.com/ivanball/__reference-app__)**: the reference app this solution was
  generated from, kept build- and test-verified.
