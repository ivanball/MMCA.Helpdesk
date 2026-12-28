# MMCA.Templates

`dotnet new` templates for the [MMCA.Common](https://www.nuget.org/packages?q=MMCA.Common)
framework: .NET 10, DDD, Clean Architecture, and CQRS, built as a modular monolith you can extract
services out of later without a rewrite.

```bash
dotnet new install MMCA.Templates
dotnet new mmca-app -n Contoso.Support --module Orders --aggregate Order
cd Contoso.Support
dotnet build Contoso.Support.slnx
dotnet test  --solution Contoso.Support.slnx
```

That generates a warning-free, test-passing, migration-ready solution: one business module across
all five layers, a REST API host, a Blazor Server + MudBlazor UI host, an Aspire AppHost, a
per-database migrations project, and domain, application, and architecture-fitness test projects.

## Templates

| Short name | Generates |
|---|---|
| `mmca-app` | the whole solution: build plumbing, one module, both hosts, the AppHost, migrations, tests |
| `mmca-module` | a new business module across all five layers, plus its test and migrations projects |
| `mmca-command` | one write-side vertical slice inside an existing module: command record + its validator + handler |
| `mmca-query` | one read-side vertical slice inside an existing module: cacheable query record + handler |
| `mmca-page` | one Blazor page for an existing module, in one of five patterns (list, detail, edit, report, task): the page, its resources, its bUnit test |

## `mmca-app` parameters

| Parameter | Default | Meaning |
|---|---|---|
| `-n, --name` | `MMCA.App` | solution and root namespace, for example `Contoso.Support` |
| `-m, --module` | `Tickets` | the first business module, plural PascalCase |
| `-a, --aggregate` | `Ticket` | that module's aggregate root, singular PascalCase |
| `-c, --child` | `Comment` | the aggregate's child entity, singular PascalCase; the type is `<aggregate><child>`, so `--aggregate Order --child Item` gives `OrderItem`, `AddItem` / `EditItem` / `RemoveItem` slices, and `/items` routes |
| `--title` | `Title` | the aggregate's main text property; error codes, the max-length constant, the DTO and request properties, the EF column, the validator rule, the UI field and column resources, and the domain tests all follow |
| `--event-verb` | `Opened` | verb of the creation integration event, past tense; `--aggregate Order --event-verb Placed` gives `OrderPlacedIntegrationEvent` and its `OrderPlacedHandler` consumer |
| `--flat` | off | generate no child collection at all: no child entity, DTO, requests, mapper, EF configuration, Add/Edit/Remove slices, endpoints, alias, or tests (makes `--child` irrelevant) |
| `--no-status` | off | generate no status axis: no status enum, no `ChangeStatus` slice, request, or endpoint, no `Status` property, no status invariant or tests |
| `--no-description` | off | generate no long-text property: no `Description` property or invariant, no max-length constant, no DTO, request, or command field, no validator rule, no EF max-length configuration, no error-resource entries, no UI field, no tests |
| `--no-owner` | off | generate no owning-user property: no `RequesterUserId` property, no create-request field or validator rule, no member on the creation integration event, no EF index, no UI field or column, no tests |
| `--no-webhooks` | off | ship outbound webhooks switched off: `Webhooks:Enabled` is `false` in the API host's settings and the settings test pins it off. The wiring, the subscription controller (404 while off) and the subscription table stay, so switching webhooks on later is a settings change |
| `--no-spanish` | off | generate an English-only app: no `*.es.resx`, no translation-completeness or Spanish accent test, no culture switcher, culture endpoint or language-switching wiring; the UI host pins every request to the default culture. The English resources and every `IStringLocalizer` use stay. `build/add-module.ps1` keeps later modules English-only too |
| `--integration-tests` | off | add `Tests/Integration/<App>.Integration.Tests` (the real API host against a throwaway SQL Server database, a round-trip test of the first module's row and, in a tenant-aware app, one test that two tenants never see, change or remove each other's rows, plus, with the worked example of `--notifications`, tests that a live message stays in its tenant) in its own `<App>.Integration.slnx`, run by `.github/workflows/integration.yml`. SQL Server only: with another `--database` the option is ignored and `dotnet new` prints a note |
| `--no-tenancy` | off | generate an app without multi-tenancy: no `ITenantEntity` or `TenantId` on the aggregates, no `AddMultiTenancy` in the API host, no tenant header from the UI host, no tenancy tests, an email unique across the whole app under `--sign-in`, and a deploy recipe whose custom domains are a plain list of host names. No module migration ships (Identity's included); the README gives the command for each. `build/add-module.ps1` keeps later modules the same |
| `--broker` | off | run the integration events over a message broker: the AppHost starts RabbitMQ (or the Azure Service Bus emulator) and attaches it to the API host, the API host registers the Azure Service Bus transport and declares the events it consumes in `Hosting/BrokerConsumers.cs`, and the deploy recipe adds an Azure Service Bus namespace (Standard tier, Entra-only access). Hosts started without the AppHost or the recipe stay in-process. `build/add-module.ps1` declares a later module's events too. SQL Server with the AppHost only: elsewhere it is ignored with a note |
| `--notifications` | off | live messages to a signed-in person: the API host serves the framework's SignalR hub (`AddPushNotifications`, `MapNotificationHub`, `PushNotifications:Enabled` on), the UI host registers the hub client and renders `NotificationListener` for a signed-in visitor only, and under the AppHost the UI host reaches the API at the endpoint the AppHost injects (`Hosting/ApiAddress.cs`). With a status and an owner it adds a worked example: a domain event handler that tells the user who raised a row when its status changes, with its tests; without either, the generated `AGENTS.md` says how to send one. The deploy recipe pins the API app to one replica (`apiMaxReplicas`, `@maxValue(1)`); a second needs a Redis backplane. Implies `--sign-in`. A later module gets no example. SQL Server with the AppHost only: elsewhere it is ignored with a note, and no sign-in arrives through it |
| `-f, --framework-version` | the version this pack was built against | the `MMCA.Common.*` version to pin (all packages move together) |
| `--local-mmca` | off | build against `../MMCA.Common/Source` instead of the published packages |
| `--no-restore` | off | skip the restore after generation |

`--flat`, `--no-status`, `--no-description` and `--no-owner` are shape decisions, not toggles: the
code for an axis you turn off is never generated, so there is nothing to delete afterwards. Passing
any of the four also drops the sample migrations, because they describe the full shape; run
`dotnet ef migrations add InitialCreate` against the shape you asked for. Plural forms are derived by
a simple English pluralizer (`Item` -> `Items`, `Entry` -> `Entries`, `Box` -> `Boxes`), so an
irregular noun needs one rename by hand.

**Reserved words.** `--aggregate`, `--child` and `--title` must not be a reserved word of C# in lower
case (`Event`, `Case`, `Operator`, `Class`): the generated code uses the lower-case form as a variable
name, so `--aggregate Event` gives `var event`, which does not compile. `dotnet new` cannot check a
value, so neither `mmca-app` nor `mmca-module` refuses it: take another name (`EventEntry`).
`build/add-module.ps1` refuses it before it writes anything. The module's own name is free
(`--module Events`).

Two shapes worth naming, because they are what most adopters reach for first:

```bash
dotnet new mmca-app -n Contoso.Catalog --module Products --aggregate Product \
  --flat --no-status --no-owner --title Name
dotnet new mmca-app -n Zeta.Orders --module Orders --aggregate Order --child Item \
  --no-owner --no-description --title CustomerName --event-verb Placed
```

`--title` and `--event-verb` are plain renames rather than shape decisions, and both are substring
replacements: a multi-word `--title CustomerName` reaches the two shipped error messages as well as
the identifiers, so `"Ticket title cannot be empty."` arrives as `"Order customerName cannot be
empty."` Identifiers have to compile; those two strings are a one-line edit in the module's error
resources after generating.

## Adding a module to a generated solution

`mmca-app` ships `build/add-module.ps1` inside every solution it generates, and that is the
supported way to add the second module. It runs `mmca-module` for you and then performs all seven
wire-ups the template can only print, plus the first EF migration:

```bash
pwsh build/add-module.ps1 -Name Orders -Aggregate Order -Child Item -EventVerb Placed
```

| Parameter | Maps to | Meaning |
|---|---|---|
| `-Name` | `-n` | the module, plural PascalCase |
| `-Aggregate` | `--aggregate` | the module's aggregate root, singular PascalCase |
| `-Child` | `--child` | rename the child entity |
| `-Title` | `--title` | rename the aggregate's main text property |
| `-EventVerb` | `--event-verb` | verb of the creation integration event |
| `-Flat` | `--flat` | no child collection |
| `-NoStatus` | `--no-status` | no status axis |
| `-NoOwner` | `--no-owner` | no owning-user property |
| `-NoDescription` | `--no-description` | no long-text property |
| `-SkipMigration` | | print the `dotnet ef migrations add` command instead of running it |
| `-Resume` | | finish a module an earlier run generated: every step but the generation runs again |
| `-KeepShared` | | complete a module of which only the `.Shared` project exists, keeping every file of it |

It must be run from the solution root, and it discovers everything else there: the solution file
(which is also the app's root namespace), the module already present, and the web host, AppHost and
architecture-test projects, all by glob. Nothing about the app that generated it is baked in, which
is why the file is declared `copyOnly` in `mmca-app`'s `template.json`: it ships verbatim, with no
token replacement, so the flag names it passes through survive whatever `--title` / `--event-verb` /
`--child` values the solution was generated with. `build/templates/stage.ps1` guards both halves of
that (the declaration, and that the script names none of the seed's own types or paths).

Every edit is anchored, a missing anchor aborts the run with the manual edit printed instead, a name
already under `Source/Modules` is refused before anything is generated, and each already-applied
step is skipped rather than duplicated. A module that exists as its messages alone (its `.Shared`
project, because another module consumes them) gets no data source and no database until it is
completed with `-KeepShared`. `build/templates/smoke.ps1` adds its second module through
this script, so the wire-ups are covered by the same code path adopters run.

## `mmca-module` parameters

Run this from your solution root. It prints the seven wire-ups it cannot perform for you (a solution
generated by `mmca-app` should use `build/add-module.ps1` above instead, which performs them).

| Parameter | Default | Meaning |
|---|---|---|
| `-n, --name` | `Sample` | the module, plural PascalCase; names the folders, projects, and namespaces |
| `--app` | required | your solution / root namespace |
| `-a, --aggregate` | required | the module's aggregate root, singular PascalCase |
| `-c, --child` | `Comment` | the aggregate's child entity, as above |
| `--title` | `Title` | the aggregate's main text property, as above |
| `--event-verb` | `Opened` | verb of the creation integration event, as above |
| `--flat` | off | as above |
| `--no-status` | off | as above |
| `--no-description` | off | as above |
| `--no-owner` | off | as above |

## `mmca-command` and `mmca-query` parameters

Run these from an existing module's `UseCases` folder.

| Parameter | Applies to | Default | Meaning |
|---|---|---|---|
| `-n, --name` | both | | the use case, PascalCase; names the folder, the namespace, and both types |
| `--app` | both | required | your solution / root namespace |
| `-m, --module` | both | required | the module the slice goes into |
| `-a, --aggregate` | both | required | the aggregate the handler loads |
| `--domain-method` | `mmca-command` | `Delete` | the guarded method the command calls on the aggregate |
| `--child-collection` | both | unset | navigation to eager-load, for example `Lines`; unset loads the aggregate root alone |

`--domain-method` is the one thing the scaffold cannot invent. Add that method to your aggregate
returning `Result` before the slice compiles, or you get
`'Order' does not contain a definition for 'Cancel'`.

## `mmca-page` parameters

Run it from your solution root, through the explicit `create` verb: without it `dotnet new` reads a
bare `list` argument as its own `list` command (`--pattern=list` also works).

```bash
dotnet new create mmca-page --pattern list --app Contoso.Support --module Shipping --aggregate Shipment
```

| Parameter | Default | Meaning |
|---|---|---|
| `--pattern` | required | `list`, `detail`, `edit`, `report` or `task` (below) |
| `--app` | required | your solution / root namespace; names the UI host and its test project |
| `-m, --module` | required | the module the page shows, plural PascalCase |
| `-a, --aggregate` | required | that module's aggregate root, singular PascalCase |
| `-c, --child` | `Comment` | the child entity, as the module was generated with it |
| `--title` | `Title` | the main text property, as the module was generated with it |
| `--event-verb` | `Opened` | the creation verb, as the module was generated with it (words the create confirmation) |
| `--flat`, `--no-status`, `--no-description`, `--no-owner` | off | the module's shape; pass the flags it was generated with |
| `--no-spanish` | off | write no Spanish resource file, for an English-only solution |

| Pattern | Page (route) | Writes |
|---|---|---|
| `list` | `<Module>` (`/<module>`): rows paged by cursor with load more, a quick create form, per-row view, status and delete | page, resources, `<Module>PageTests` |
| `detail` | `<Aggregate>Detail` (`/<module>/{id}`): details with save, status, the child list with add, edit and remove, delete | page, scoped CSS, resources, `<Aggregate>DetailPageTests` |
| `edit` | `<Aggregate>Edit` (`/<module>/new`, `/<module>/{id}/edit`): create and edit, per-field refusals, a reload offer on a stale row version | page, code-behind, resources, `<Aggregate>EditPageTests` |
| `report` | `<Aggregate>History` (`/<module>/{id}/history`): the change history, oldest first, through the framework's audit-history endpoint | page, code-behind, resources, `<Aggregate>HistoryPageTests` |
| `task` | `<Aggregate>StatusChange` (`/<module>/{id}/status`): one command (the status change), then back to `returnUrl` | page, code-behind, resources, `<Aggregate>StatusChangePageTests` |

The page goes into `Components/Pages/<Aggregate>Pages/` of the UI host and its tests into
`Pages/<Aggregate>Pages/` of the UI host's tests: one folder per aggregate, so no folder grows with the
number of modules (`FolderWidthTests` allows 12 code files).

The template writes new files only. Everything that belongs in a file you already have is PRINTED
after generation, the way `mmca-module` prints its wire-ups:

- **The API client methods the page calls**, as code cut to the module's shape. The client is one
  partial class: `Services/<Short>ApiClient.cs` (`<Short>` is the last segment of `--app`) holds what
  every module shares, and each module's calls live in `Services/<Short>ApiClient.<Module>.cs`. The
  first page of a later module prints that whole file; for the next pages, add the methods the client
  does not declare yet. Every name carries the aggregate (`Get<Aggregate>Async`,
  `Change<Aggregate>StatusAsync`, `Add<Aggregate><Child>Async`), so one that is already there is that
  module's own. The report pattern needs none: it reads through `IAuditHistoryUIService`, which the
  client already implements. An app generated by 1.109.0 or earlier has all its calls in one file
  whose class is not partial: write `public sealed partial class` there once.
- **The UI host's reference to the module**: for a module added after the first one, a
  `ProjectReference` to its Shared project. The page and the client file carry their own `using`.
- **The links into the page.** The layout has no menu; the patterns link to each other (list to
  detail, edit and task; detail to edit and report).

Two limits. The `task` pattern is the status change, so with `--no-status` it writes nothing and
prints why. And `dotnet new` refuses to create a page that already exists (the first module's five
come with `mmca-app`), so it never overwrites one: delete the page first if you mean to regenerate it.
It looks in the aggregate's folder only: an app generated by 1.109.0 or earlier has its pages directly
in `Components/Pages/`, so there do not generate a page it has already, or two pages answer one route.
The pages need MMCA.Common 1.359.0 or later: raise every `MMCA.Common.*` version of an older app first.

Full reference: <https://ivanball.github.io/docs/guides/common-TEMPLATES.html>.
Getting started (six steps to a running app):
<https://ivanball.github.io/docs/guides/common-GETTING-STARTED.html>.
What the generated code does, phase by phase:
<https://ivanball.github.io/docs/guides/common-BUILD-BY-HAND.html>.

## Known fault in 1.101.0 to 1.104.0: `--notifications`

An app generated by one of these versions with `--notifications`, a status and an owner holds a
handler, `NotifyRequesterOfStatusChangeHandler`, that takes the message sender in its constructor.
Event handlers are singletons and the sender needs a scope, so:

- the API host does not start in Development ("Cannot consume scoped service
  '...IPushNotificationSender' from singleton '...IDomainEventHandler...'");
- in any other environment it starts, but in a tenant-aware app the messages reach nobody.

An app generated with `--no-status`, `--no-owner` or without `--notifications` does not hold the handler.
To repair an affected app, edit the handler in the first module's Application project
(`<Module>/DomainEventHandlers/`):

```csharp
using Microsoft.Extensions.DependencyInjection;

public sealed class NotifyRequesterOfStatusChangeHandler(
    IServiceScopeFactory scopeFactory,              // was: IPushNotificationSender sender
    ILogger<NotifyRequesterOfStatusChangeHandler> logger)
    // the base class stays as generated
{
    // HandleSafelyAsync becomes async; its early exit becomes a plain return, and the send:
    await using var scope = scopeFactory.CreateAsyncScope();
    await scope.ServiceProvider.GetRequiredService<IPushNotificationSender>().SendToUserAsync(/* as generated */);
}
```

A tenant-aware app also needs MMCA.Common 1.354.0 or later: from that version the scope a handler
opens has the tenant of the request that saved the change. Give any handler of your own that takes a
sender, a repository or a unit of work in its constructor the same repair.

## How this package is built

The template content is the [MMCA.Helpdesk](https://github.com/ivanball/MMCA.Helpdesk) reference
application itself, staged at pack time. There is no second copy of the solution, so the template
cannot drift from the app whose CI keeps it building.
