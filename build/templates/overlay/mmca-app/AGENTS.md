# AGENTS.md

Guidance for every coding agent working in this solution (Claude Code imports this file from
`CLAUDE.md`; Copilot, Codex and Cursor read it directly). The solution was scaffolded with
`dotnet new mmca-app` on the MMCA.Common framework: .NET 10, DDD, Clean Architecture, CQRS, a
modular monolith whose modules can later be extracted into services without a rewrite.

Below, `<App>` is this solution's root namespace (the `.slnx` file's base name), `<Module>` a module
folder under `Source/Modules/`, and `<Aggregate>` its aggregate root. Discover them from the tree;
never guess them.

## Build and test

```bash
dotnet build <App>.slnx                  # warning-free: warnings are errors, five analyzers at error severity
dotnet test  --solution <App>.slnx       # domain + application + architecture tests, no database needed
dotnet test --project Tests/Modules/<Module>/<App>.<Module>.Domain.Tests/<App>.<Module>.Domain.Tests.csproj -- --filter-method "*MethodPattern*"
```

The tests run on Microsoft Testing Platform, not VSTest: a single test is targeted by project plus a
filter after `--` (`--filter-method` or `--filter-class`). Run the Aspire AppHost only
from an interactive terminal; launched headless it stalls at startup.

## Add code through the templates, not by hand

The `MMCA.Templates` pack generates every shape this solution grows by. A hand-written slice or
module compiles and still misses wiring that the templates get right and the tests check.

- **A whole module**: from the solution root, `pwsh build/add-module.ps1 -Name <Module> -Aggregate <Aggregate>`
  (run it with `-?` for the shape options). It drives `dotnet new mmca-module` and then performs
  the wire-ups the template can only print: solution entries, host and architecture-test
  references, the identifier-alias link, the architecture-map lines, error resources, the strongly
  typed identifier registration, the module's database and data-source routing, and the first EF
  migration. `dotnet new mmca-module` on its own
  leaves all of those to you. In a solution generated with sign-in (it has `Source/Modules/Identity`)
  the script passes `--sign-in`, so the new module's endpoints require a signed-in caller; Identity is
  never counted as the first module.
<!-- template:begin noTenancy -->
  This solution was generated with `--no-tenancy`, and the script passes it on, so the new module's
  rows are shared by every caller its endpoints admit, like the first module's.
<!-- template:end noTenancy -->
- **A command (write) slice**: from `Source/Modules/<Module>/<App>.<Module>.Application/<Module>/UseCases`,
  `dotnet new mmca-command -n <UseCase> --app <App> --module <Module> --aggregate <Aggregate> --domain-method <Method>`.
  Add `--child-collection <Navigation>` only when the handler must eager-load a child collection.
- **A query (read) slice**: from the same folder,
  `dotnet new mmca-query -n <UseCase> --app <App> --module <Module> --aggregate <Aggregate>`.
- **A Blazor page**: from the solution root,
  `dotnet new create mmca-page --pattern <list|detail|edit|report|task> --app <App> --module <Module> --aggregate <Aggregate>`,
  plus the shape flags the module was generated with (`--child`, `--flat`, `--no-status`,
  `--no-owner`, `--no-spanish` and the rest; `dotnet new mmca-page -h` lists them), plus `--sign-in`
  when the solution has `Source/Modules/Identity`, so the page requires a signed-in visitor. It writes the
  page, its resources and its component test, never an existing file: the API client methods the
  page calls (they go into the module's own `Services/<Short>ApiClient.<Module>.cs`, one part of the
  client class), the UI host's reference to a later module and the links into the page are printed
  for you to apply. Keep the `create` verb: without it `dotnet new` reads `list` as its own command.

Generate slices from that exact folder: the templates write their files relative to it. The command
slice writes no cache-invalidation test; the shared convention test and the module's
cache-invalidation tests cover a new command by reflection. The `.claude/skills/slice` skill walks
through the whole sequence.

## Framework rules that fail quietly when broken

- **Every handler registration goes inside `AddMmcaApplicationPipeline(...)`** in the API host's
  `Program.cs`. The call runs `AddApplication()`, then its `Register` steps, then
  `AddApplicationDecorators()` last, and seals the pipeline; decorators wrap only handlers that
  already exist. Non-handler registrations (`AddInfrastructure`, `AddAPI`, health checks) stay
  outside it. Handlers are convention-scanned, so a new slice needs no DI line at all.
- **The decorator order is fixed by the framework** (commands: view-as guard, feature gate,
  authorization, logging, caching, validation, timeout, transaction, handler; queries drop the
  view-as guard and the transaction). Do not reorder it or wrap a handler by hand.
- **A hand-written handler beats `AddEntityCrud<...>()` only when it is appended**, in the module's
  Application `DependencyInjection.cs`. The convention scan appends, `AddEntityCrud` registers with
  `TryAdd`, and the container resolves the last registration, so a scanned handler for the same verb
  wins in either call order. A hand registration made with `TryAdd` AFTER `AddEntityCrud` loses the
  verb to the generic handler, with no error.
- **A command evicts its aggregate's cache through `ICacheInvalidating<Aggregate>`** and states no
  `CachePrefix`: the framework supplies `"{typeof(Aggregate).FullName}:"`. A query's
  `IQueryCacheable.CacheKey` is matched against that by string prefix, so build it from
  `<Aggregate>CacheKeys` in `<App>.<Module>.Application/<Module>/`, whose `Prefix` is the same entity
  prefix; a key that drifts outside it is never evicted and nothing fails.
  `CacheInvalidationConventionTests` fails a command with a hand-written prefix, and the module's
  cache-invalidation test fails one that names another aggregate.
- **Every data-carrying command has a FluentValidation validator.** `CommandValidatorCoverageTests`
  fails the build otherwise. Validators check input shape; business rules live on the aggregate.
- **Errors are `Result` / `Result<T>`, not exceptions.** Aggregates are created through a static
  `Create(...)` factory returning `Result<T>`, never a public constructor, with invariants composed
  through `Result.Combine`.
<!-- template:begin tenancy -->
- **Every module entity is tenant-scoped (`ITenantEntity`) or declared global** in the architecture
  tests' `GlobalEntityTypes` with a reason. Add the marker unless every tenant truly shares the rows.
<!-- template:end tenancy -->
- **Integration events are a frozen wire contract.** Version an event deliberately and update
  `ExpectedContract` in `IntegrationEventContractTests` in the same change.
- **An event handler is a singleton and never takes a scoped service in its constructor.** The module
  scan registers domain and integration event handlers once per process, so a repository, a unit of
  work or a sender taken there would belong to one scope for good, and the API host refuses to start in
  Development. Take `IServiceScopeFactory` and open a scope per call. An integration event handler that
  needs scoped services derives from `ScopedIntegrationEventHandlerBase<TEvent>`, which opens the scope
  and hands over its provider. `ScopedCaptureCheck.Find(services)` in `MMCA.Common.Testing` names every
  singleton that breaks this.
<!-- template:begin tenancy -->
- **The scope an event handler opens has the tenant of the scope that saved or published**, so its reads,
  writes and messages stay in that tenant with no code. `SetAllTenants()`, or `SetTenant` with another
  tenant, throws there. Work for another tenant, or for all of them, opens its scope with
  `IServiceScopeFactory.CreateTenantScope` (`MMCA.Common.Infrastructure.Persistence.DataSources`), in the
  module's Infrastructure project.
<!-- template:end tenancy -->
- **An event that must arrive in order implements `IHasOrderingKey` explicitly**:
  `string? IHasOrderingKey.OrderingKey => ...`, never a public `OrderingKey` property. A public
  property is a payload member, so it enters the frozen contract and the serialized event. Keep the
  key as narrow as the ordering really is (one aggregate's id): rows that share a key are delivered
  one at a time, and a failing row holds back the later rows of its key until it succeeds or is
  dead-lettered.
- **A publish names the entity it belongs with**: `IEventBus.PublishForAsync<Aggregate>(...)`, and
  `IInternalCommandScheduler.ScheduleForAsync<Aggregate>(...)` for a deferred command. Each module
  has its own database, and the owner is what puts the row in that database, in the transaction
  that saves the entity. The owner-less `PublishAsync` and `ScheduleAsync` write to the one source
  the host configures (`Outbox:DatabaseName`, `InternalCommands:DatabaseName`), which is another
  module's database for every module but one. `OwnerRoutedMessagingTests` fails an owner-less call
  in module code.
<!-- template:begin noBroker -->
- **The outbox is off on the in-process bus and on under a broker.** With no `MessageBus:Provider`
  an integration event is dispatched in this process once the transaction commits: nothing retries
  a failed handler, and an event raised just before the process stops is lost. Set
  `MessageBus:EnableOutbox` to `true` in the API host's settings when an event has to survive
  either; the table is part of the model either way, so no migration is needed. Never set it to `false`: a broker transport
  turns the outbox on by itself and refuses an explicit `false` at startup.
<!-- template:end noBroker -->
<!-- template:begin broker -->
- **This app runs over a message broker, and the outbox is on wherever it does.** The AppHost starts
  one (RabbitMQ, or the Azure Service Bus emulator when the `<APP>_BROKER` environment variable reads
  `servicebus`) and the deploy recipe adds an Azure Service Bus namespace; both hand the API host
  `MessageBus:Provider`, and a broker transport turns the outbox on by itself, so an event commits
  with the entity and is retried until it is delivered or dead-lettered. Never set
  `MessageBus:EnableOutbox` to `false`: the host refuses it at startup. Never name a provider in the
  API host's own settings files either: a host started without the AppHost or the recipe (the
  tests, a bare `dotnet run`) stays on the in-process bus, which is what lets the tests run with no
  broker.
- **Over a broker the API host receives only the events it declares.** One
  `consumers.RegisterIntegrationEventConsumer<Event>()` line per integration event a module
  handles, in `BrokerConsumers.Register` (the API host's `Hosting/` folder). An event left out is
  published to a topic nobody reads, with no error; `BrokerConsumerCoverageTests` fails the build
  instead, and `build/add-module.ps1` adds the line for a module it adds. A new handler for a new
  event in an existing module needs the line by hand.
<!-- template:end broker -->
<!-- template:begin notifications -->
- **A live message is sent from a domain event handler.** Handle the domain event that says what
  changed (derive from `SafeDomainEventHandler<TEvent>` in the module's Application project, where the
  module scan finds it), open a scope, take the framework's `IPushNotificationSender` from it and call
  `SendToUserAsync(userId, title, body, cancellationToken: ...)`. The handler runs
  after the save, so a failed send is logged and propagates while the change itself stays saved. Put
  what the message needs on the event (the user to tell, the name to show) rather than reading the
  aggregate back. The UI host shows each message as a toast to a signed-in person only, through
  `NotificationListener` in `MainLayout.razor`. When the sample module was generated with a status
  and an owner, its Application project holds the worked example under `<Module>/DomainEventHandlers/`,
  with its tests under `Tests/Modules/<Module>/<App>.<Module>.Application.Tests/Notifications/`.
- **The deployed API runs one replica while live messages are on.** Delivery is in-process SignalR,
  so the recipe pins the API app's own ceiling, `apiMaxReplicas`, to 1 (`@maxValue(1)` in
  `infra/main.bicep`); a second API replica needs a backplane such as Redis first. Locally the UI
  host connects to the API at the endpoint the AppHost injects (`Hosting/ApiAddress.cs`), because a
  WebSocket client accepts no service-discovery name.
<!-- template:end notifications -->
- **Code outside the command pipeline evicts cached reads through `IEntityCacheInvalidator`**
  (`InvalidateAsync<Aggregate>()`): an integration event consumer, a scheduled job, a background
<!-- template:begin tenancy -->
  service. Cached reads are keyed per tenant, so `ICacheService.RemoveByPrefixAsync` called from
  such code builds a key the read was never stored under and misses with no error.
<!-- template:end tenancy -->
<!-- template:begin noTenancy -->
  service. The framework builds the keys of cached reads itself, so `ICacheService.RemoveByPrefixAsync`
  called from such code can build a key the read was never stored under and miss with no error.
<!-- template:end noTenancy -->
- **Every `MMCA.Common.*` package version moves together** in `Directory.Packages.props`.

## Folders and naming

- Feature by folder, use case by leaf: Domain, Application and Shared lead with the feature folder
  (`<Module>/`); API, UI and Infrastructure lead with a technical root (`Controllers/`, `Pages/`,
  `Persistence/`). Follow the layout the module already has rather than inventing a second one.
  One use case per `<Module>/UseCases/<UseCase>/` folder. The pages of one aggregate share
  `Components/Pages/<Aggregate>Pages/` in the UI host, their tests `Pages/<Aggregate>Pages/`.
- At most 12 direct code files per folder (`FolderWidthTests`); split by concern before that.
- Never name a sub-folder `Domain`, `Application`, `Infrastructure`, `API` or `UI` inside a module
  project: the module name is derived from those namespace segments.
- Namespaces follow folders. File-scoped namespaces, braces always, `_camelCase` private fields,
  `var` by default (required where the type is apparent; an explicit type elsewhere is allowed).
- Every new layer assembly is registered in the architecture map under `Tests/Architecture/`, or
  the layering rules silently stop covering it (`build/add-module.ps1` does this for a module).
- Every migrations project is listed in `DesignTimeFactoryHostSettingsTests`, or its framework-table
  flags drift from the API host's settings unnoticed (`build/add-module.ps1` does this too).

## Never

- Never add a per-module `DbContext`: one context class per database engine, one instance per database.
- Never reference a broker SDK from Domain, Application or Shared; use `IEventBus` and the outbox.
- Never weaken an architecture test, an analyzer rule or an allowlist to make a build pass. Fix the code.
