// Each fitness-function test class is a thin subclass of a framework base, supplying the repo map.
// The rule bodies live once in MMCA.Common.Testing.Architecture and run identically across repos.
namespace MMCA.Helpdesk.Architecture.Tests;

public sealed class LayerDependencyTests : LayerDependencyTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

public sealed class DomainPurityTests : DomainPurityTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

public sealed class ModuleIsolationTests : ModuleIsolationTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

public sealed class SharedLayerTests : SharedLayerTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

// Opt into the cross-source specification rule: a spec must filter on its entity's own columns, not
// navigate to another entity (which would not translate if that entity ever lives in a different data
// source). Use CrossSourceSpecification for cross-source filters. Vacuous today (Tickets has no specs),
// but keeps the reference app consistent and guards future specs.
public sealed class SpecificationConventionTests : SpecificationConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

// Gate the integration-event schema-versioning convention (ADR-010): every concrete integration event
// inherits BaseIntegrationEvent, declares an int SchemaVersion, and lives in a *.IntegrationEvents
// namespace in the Shared layer. Tickets ships TicketOpenedIntegrationEvent, so this is non-vacuous and
// closes the enforcement gap (the rule was previously only subclassed in ADC and Store).
public sealed class EventConventionTests : EventConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

// Gate the ADR-016 lockstep invariant this seed participates in: all MMCA.Common.* pins in
// Directory.Packages.props must share one version, so a partial sweep is caught at build time even in
// this reference app (which defaults to local-source mode but keeps package-mode pins for consumers
// who delete local.props).
public sealed class FrameworkVersionConsistencyTests : FrameworkVersionConsistencyTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

// Gate the ADR-035 optimistic-concurrency contract: no *UpdateRequest implements IConcurrencyAware.
// The token a conditional update is checked against comes from the If-Match header, so one in the
// body would give the same check a second, competing source. Non-vacuous: TicketUpdateRequest is the
// request the rule inspects.
public sealed class ConcurrencyConventionTests : ConcurrencyConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

// Gate the idempotency-intent convention: every POST action in the API layer must carry either
// [Idempotent] (the Idempotency-Key filter replays the first response on a retry) or
// [NonIdempotent("why")]. Non-vacuous: TicketsController's POST actions are all opted in, so a new
// POST added without a declaration fails the build.
public sealed class IdempotencyConventionTests : IdempotencyConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

// The remaining applicable shared rules, adopted for full consumer parity with ADC/Store (drift
// plan H1): naming, handler, controller, entity, and immutability conventions, the frozen
// integration-event wire contract, the transport-at-the-edge extraction rules, the PII/erasure
// convention, slice cohesion, and the constructor-dependency ceiling.
public sealed class NamingConventionTests : NamingConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

public sealed class HandlerConventionTests : HandlerConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

public sealed class ControllerConventionTests : ControllerConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

public sealed class EntityConventionTests : EntityConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

public sealed class ImmutabilityTests : ImmutabilityTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

public sealed class IntegrationEventContractTests : IntegrationEventContractTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    // Frozen wire contract for the module's async API. Update DELIBERATELY when evolving an
    // integration event (version it per ADR-010; never a silent reshape).
    protected override IReadOnlyList<string> ExpectedContract =>
    [
        "Tickets.TicketOpened.v1 { RequesterUserId:Int32, TicketId:Int32 }",
    ];
}

public sealed class MicroserviceExtractionTests : MicroserviceExtractionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

// template:begin signInSwap
// The Identity module's account is the one entity that holds personal data (its email and display
// name carry [Pii]), so it is the one anonymizable entity and the one sample: the behavioral fact
// builds it, anonymizes it and checks that only [Pii] members changed. The sample is built in code
// from an obviously synthetic address. Every other module refers to people by int user ids.
public sealed class PiiConventionTests : PiiConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    protected override IReadOnlyDictionary<Type, Func<object>> AnonymizableSamples { get; } =
        new Dictionary<Type, Func<object>>
        {
            [typeof(MMCA.Helpdesk.Identity.Domain.Users.User)] = static () =>
                MMCA.Helpdesk.Identity.Domain.Users.User.Create(
                    1,
                    "sample.person@example.test",
                    "Sample Person",
                    MMCA.Helpdesk.Identity.Domain.Users.UserRole.Member).Value!,
        };
}
// template:end signInSwap

// Audit-trail secrets: on every IAuditedEntity, a string or byte[] property named like a secret (Hash,
// Secret, Token, Salt, Password) carries [Sensitive] or [Pii], so the trail records the redaction
// placeholder instead of the value. No audited Tickets property is named like a secret, and that is
// the state the gate defends; the floor below keeps it from passing without reading anything.
public sealed class AuditedSecretConventionTests : AuditedSecretConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    // Measured: the aggregate root Ticket is the one IAuditedEntity, and it survives every scaffold
    // shape, so the floor needs no template region.
    protected override int MinimumAuditedEntities => 1;
}

public sealed class SliceCohesionTests : SliceCohesionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

// template:begin spanish
// Translation completeness (ADR-027): the seed ships real en + es localization (the Tickets pages'
// resx pairs + the Tickets error resources), so every base .resx must keep a complete, non-empty
// Spanish sibling. The prior "single-locale" N/A rationale was factually stale once the es resources
// shipped; this gate makes the bilingual state enforced rather than assumed. An English-only app
// (generated without Spanish) has no second culture to require, so it carries no subclass at all,
// which is what the framework base asks of a single-locale repo.
public sealed class TranslationCompletenessTests : LocalizationResourceTestsBase
{
    // Non-vacuous floor: one base resource per UI page plus the module's error resources, each with a
    // Spanish sibling. A list rather than a number, so the shape without a status axis drops the
    // status-change page's entry together with the page; SpanishAccentTests reads the same count.
    private static readonly string[] ShippedBaseResources =
    [
        "Tickets",
        "TicketDetail",
        "TicketEdit",
        "TicketHistory",
        // template:begin status
        "TicketStatusChange",
        // template:end status
        "TicketsErrorResources",
    ];

    internal static int ShippedBaseResourceCount => ShippedBaseResources.Length;

    protected override IReadOnlyCollection<string> RequiredCultures => ["es"];

    protected override int MinimumBaseResources => ShippedBaseResourceCount;
}

// template:end spanish
// Localized-text convention (ADR-027): user-visible literals (snackbar messages, page heading
// properties, browser-tab markup, breadcrumb labels, and literal nav items) are disallowed in razor
// files. All display text must resolve through IStringLocalizer resources so it follows the selected
// language.
public sealed class LocalizedTextConventionTests : LocalizedTextConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    // The seed has 11 razor files (10 without the status-change page); a floor of 5 catches a wrong
    // scan root.
    protected override int MinimumScannedFiles => 5;
}

// Command-validation coverage: the Validating decorator runs FluentValidation before the transaction
// opens, so a data-carrying command with no validator walks whatever the caller sent straight into the
// handler. Non-vacuous here: every ticket command is covered by a validator in the module's Application
// layer, the identifier-only ones included; their validators assert only that an id arrived, which is
// all there is to assert.
//
// AllowedUnvalidatedCommands is deliberately NOT overridden, and that is a template property as much
// as a seed one. An allowlist entry is a full type name, and the rule matches it exactly or as a
// namespace prefix, so entries written here name THIS module's use cases and can cover no other: a
// generated app that runs build/add-module.ps1, or scaffolds a slice with dotnet new mmca-command,
// gets commands under names no entry inherited from the seed can anticipate. Covering the
// identifier-only commands with real validators instead is what makes the gate survive every rename
// and every module an adopter adds. Keep this list empty; write the validator.
public sealed class CommandValidatorCoverageTests : CommandValidatorCoverageTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    // template:begin childStatus
    /// <summary>
    /// The scan finds 7 handled, data-carrying commands in the Tickets module. The floor sits just
    /// below that so adding or renaming one does not trip it, while the module dropping out of the map
    /// (which would make the coverage rule vacuous) still fails loudly.
    /// </summary>
    protected override int MinimumCommands => 6;
    // template:end childStatus
}

// Payload purity for the async API (ADR-010): every concrete integration event ships from a *.Shared
// assembly (the only layer a consuming module may reference), and no property on its wire shape reaches
// a type declared in a *.Domain assembly, nested payload records included. Non-vacuous: the module's
// integration event is the one the rule inspects, beside the frozen contract above.
public sealed class IntegrationEventPayloadPurityTests : IntegrationEventPayloadPurityTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

// Parameterized SQL only: FromSqlRaw, SqlQueryRaw, ExecuteSqlRaw and ExecuteSqlRawAsync take a plain
// string, so a concatenated value compiles and every distinct value defeats plan reuse. The
// interpolated siblings and the framework's IRawSqlQueryExecutor stay allowed. AllowedFiles is
// deliberately not overridden: this seed has no raw call site to ratchet away from, and the scaffold
// should hand an adopter an empty list rather than an inherited exemption.
public sealed class RawSqlConventionTests : RawSqlConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

// The model boundary (rubric section 16): no layer outside Infrastructure names a language-model SDK
// (Anthropic.*, Microsoft.Extensions.AI*, OpenAI.*, Azure.AI.*), and none references the governed
// MMCA.Common.AI package. Vacuous today (this seed calls no model at all), and that is the state the
// gate defends: the first adopter who reaches for a model has to do it at one place.
public sealed class AiDependencyIsolationTests : AiDependencyIsolationTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}

// Feature-flag lifecycle (ADR-031): every flag constant on a static *Features class in a Shared layer
// declares [FeatureFlag] as Permanent or Temporary with an ISO RemoveBy, and a temporary one past that
// date fails the build (the dead-toggle detector). Vacuous on the module side today (this seed declares
// no *Features class), and that is the state the gate defends: the first flag an adopter adds has to
// say whether it is a capability switch or a rollout toggle with an end date.
public sealed class FeatureFlagLifecycleTests : FeatureFlagLifecycleTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}
// template:begin tenancy

// Tenant scope (ADR-073): this seed is the framework's tenancy host, so every entity carrying a TenantId
// must implement ITenantEntity, and every module entity must be tenant-scoped or named in
// GlobalEntityTypes with the reason every tenant shares its rows. Non-vacuous: every module entity
// implements ITenantEntity today, and the base fails when it finds no module entity at all. Keep
// GlobalEntityTypes a reviewed inventory: an entry is a decision that rows cross tenants, never a way
// to quiet the rule.
public sealed class TenantScopeConventionTests : TenantScopeConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}
// template:end tenancy

// Strongly typed identifiers (ADR-115): every wrapper a mapped assembly declares is a readonly record
// struct whose only instance state is the wrapped Value, which is the shape the framework's JSON
// converter, EF converter and route binding are written against. Non-vacuous while the module's child
// identifier is a wrapper; a scaffold with no child collection declares none and the base passes
// vacuously, which is why the module-level count below sits in the child region.
public sealed class StronglyTypedIdTests : StronglyTypedIdTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    // template:begin child
    [Fact]
    public void TheTicketsModule_DeclaresExactlyOneStronglyTypedId()
    {
        var identifiers = Map.Layers
            .Where(layer => layer.Module == "Tickets")
            .Select(layer => layer.Assembly)
            .Distinct()
            .SelectMany(assembly => assembly.GetTypes())
            .Where(MMCA.Common.Shared.Identifiers.StronglyTypedId.IsStronglyTypedId)
            .ToList();

        identifiers.Should().ContainSingle(
            "the module adopts one wrapper, its child identifier, and every other identifier stays the primitive alias")
            .Which.Should().Be(typeof(MMCA.Helpdesk.Tickets.Shared.Tickets.TicketCommentId));
        MMCA.Common.Shared.Identifiers.StronglyTypedId.GetValueType(identifiers[0]).Should().Be<int>(
            "the wrapper keeps the int identity column it replaced");
    }
    // template:end child
}

// NOT adopted (legitimately inapplicable, not an enforcement gap): ConstructorDependencyCountTestsBase
// scans Application *Service classes and deliberately fails when it finds none (anti-vacuity guard).
// This seed's Application layer is handlers-only. Subclass it (ceiling 7, matching ADC) as soon as the
// first Application *Service appears. DataResidency/BrandColorToken/FormsConvention stay N/A for
// reduced-scope reasons (single-region, no branded CSS, MudForm-less). The other bases this seed does
// template:begin tenancySwap
// not subclass, one reason each (the adopted ones live in the Governance, Layering, Security, Tenancy,
// template:end tenancySwap
// Tickets and Ui folders, and the UI host's runtime ones in MMCA.Helpdesk.UI.Web.Tests):
// - CloudVendorIsolationTestsBase: framework-only. ADR-134 scopes it, with EnforceCloudVendorBoundary,
//   to MMCA.Common's core packages; an app's core layers are already barred from the broker SDKs by
//   the Shared package's buildTransitive targets and by MicroserviceExtractionTests above.
// - ObservabilityConventionTestsBase and CostTagConventionTestsBase: both read infra/main.bicep (and
//   infra/OPERATIONS.md) as embedded resources, and this seed ships no infra/ folder. Subclass them
//   with the first deployment template.
// - MessageBusBackpressureTestsBase: it checks each extracted service's MessageBus section, and this
//   seed is one host on the in-process bus with no MessageBus section. Subclass it when Tickets is
//   extracted onto a broker.
// - HandlerTestCoverageTestsBase: every handler here is named by a test, so it would pass, but this
//   project also ships in the generated app, where the mmca-command and mmca-query templates add a
//   handler with no test: the rule would turn the adopter red on a slice the templates just generated.
// - UIArchitectureConventionTestsBase: fails today. Both pages keep their logic in inline @code blocks
//   longer than its 120-line cap and there is no .razor.cs for its floor; adopting means moving both
//   blocks into code-behind partials, which also moves their template regions and stage.ps1 anchors.
// - LifetimeTokenConventionTestsBase: no component owns a CancellationTokenSource and there is no
//   .razor.cs, so its code-behind floor could only pass at 0 (vacuously). Subclass it with the
//   code-behind split above.
// - AggregateConventionTestsBase: written for repos with no business module. This map declares one,
//   and EntityConventionTests above applies the fuller aggregate rules to it.
// - PermissionCoverageTestsBase: this seed has no permission catalog and grants no role anything
//   (identity-flags spec, 2026-11-08), so audit:view and webhooks:manage deny every caller by design
//   until Identity arrives. Subclass it with the Identity module's role grants.
// - RouteAuthorizationTestsBase and PagePermissionRouteAuthorizationTestsBase: the UI host has no
//   sign-in and gates no page by role or permission, so the governed set is empty and the floor of 1
//   would fail. Subclass whichever fits with the first gated page.
// template:begin tenancySwap
// - PublicCachedReadScopeTestsBase: no controller carries [PublicCachedReads] (every read is tenant
//   scoped), so its floor of 1 would fail. Subclass it with the first shared-cache controller.
// template:end tenancySwap
// - McpToolAccessDeclarationTestsBase: no MCP tool is declared, so its floor of 1 would fail.
// - ProtoContractTestsBase: no .proto contract ships; the module talks over HTTP and integration
//   events, whose wire contract IntegrationEventContractTests above freezes.
// - ProcessTimeoutConventionTestsBase: no IProcessTimeoutCommand exists, so its floor of 1 would fail.
// template:begin signInSwapAlso
// - PiiInventoryTestsBase: it reconciles [Pii] members against a PRIVACY.md inventory, and this seed
//   ships no PRIVACY.md (its only [Pii] members are the account's email and display name, which
//   PiiConventionTests above covers). Subclass it with the first PRIVACY.md.
// template:end signInSwapAlso
// - ManualCaseTraitTestsBase and PageE2ECoverageTestsBase: both resolve against tiers this seed does
//   not have (a manual test suite under Docs/, an E2E test project). Subclass each with that tier.
// - SortableColumnConventionTestsBase: no MudDataGrid; the ticket list is a MudTable with no sortable
//   column, so the scan would read nothing it governs.
// - The runtime conformance bases in MMCA.Common.Testing: OpenApiContractTestsBase,
//   ProblemDetailsContractTestsBase and ServiceInfoVersioningContractTestsBase boot the API through a
//   database-backed IntegrationTestBase fixture, and GracefulShutdownTestsBase boots it in Production,
//   where it initializes its database first; this test run has no database. MmcaGatewayHardening,
//   AuthPreferences and the orchestration-to-Bicep parity base need a Gateway, the Identity
//   endpoints and infra/ Bicep, none of which this monolith ships (the parity base goes unnamed on
//   purpose: its type name carries the token the --no-aspire shape sweep in
//   build/templates/smoke.ps1 requires gone from a generated app). FallbackAuthorizationTestsBase pins a UI host's fallback
//   authorization policy, and this UI host registers no authentication at all (it calls the API
//   server-side with no user token); subclass it when the UI gains a sign-in.
