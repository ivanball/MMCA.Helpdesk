namespace MMCA.Helpdesk.Architecture.Tests;

/// <summary>
/// Declares every framework and module layer assembly for MMCA.Helpdesk. The shared architecture
/// rule library (in MMCA.Common.Testing.Architecture) is parameterized by this map, so the layering,
/// module-isolation, and transport-at-edges rules run identically here (ADR-015).
/// </summary>
internal sealed class HelpdeskArchitectureMap : ArchitectureMapBase
{
    public override string RepoToken => "MMCA.Helpdesk";

    protected override IEnumerable<LayerRef> DefineLayers() =>
    [
        // Framework (MMCA.Common)
        Framework(Layer.Shared, typeof(MMCA.Common.Shared.Abstractions.Result).Assembly),
        Framework(Layer.Domain, typeof(MMCA.Common.Domain.Entities.BaseEntity<>).Assembly),
        Framework(Layer.Application, typeof(MMCA.Common.Application.Services.Query.EntityQueryService<,,>).Assembly),
        Framework(Layer.Infrastructure, typeof(MMCA.Common.Infrastructure.Persistence.DbContexts.ApplicationDbContext).Assembly),
        Framework(Layer.Api, typeof(MMCA.Common.API.Controllers.ApiControllerBase).Assembly),

        // Tickets module
        Module("Tickets", Layer.Domain, typeof(MMCA.Helpdesk.Tickets.Domain.Tickets.Ticket).Assembly),
        Module("Tickets", Layer.Application, typeof(MMCA.Helpdesk.Tickets.Application.ClassReference).Assembly),
        Module("Tickets", Layer.Infrastructure, typeof(MMCA.Helpdesk.Tickets.Infrastructure.AssemblyReference).Assembly),
        Module("Tickets", Layer.Shared, typeof(MMCA.Helpdesk.Tickets.Shared.Tickets.TicketDTO).Assembly),
        Module("Tickets", Layer.Api, typeof(MMCA.Helpdesk.Tickets.API.Controllers.TicketsController).Assembly),

        // The Blazor UI. The seed has no module UI library: the ticket pages live in the UI host, so
        // the host assembly is the module's UI layer. Registering it is what makes the UI layering
        // facts (no UI reference to Domain, Application or Infrastructure) and the state-management
        // convention read real pages instead of an empty set.
        Module("Tickets", Layer.Ui, typeof(MMCA.Helpdesk.UI.Web.Components.App).Assembly),

        // template:begin signIn
        // Identity module (sign-in accounts). No UI layer of its own: the sign-in pages are the
        // framework's, routed by wrappers in the UI host.
        Module("Identity", Layer.Domain, typeof(MMCA.Helpdesk.Identity.Domain.Users.User).Assembly),
        Module("Identity", Layer.Application, typeof(MMCA.Helpdesk.Identity.Application.Users.Authentication.IdentityAuthenticationService).Assembly),
        Module("Identity", Layer.Infrastructure, typeof(MMCA.Helpdesk.Identity.Infrastructure.Persistence.Seeding.FirstAdministratorSeeder).Assembly),
        Module("Identity", Layer.Shared, typeof(MMCA.Helpdesk.Identity.Shared.Users.UserRoleName).Assembly),
        Module("Identity", Layer.Api, typeof(MMCA.Helpdesk.Identity.API.Controllers.AuthController).Assembly),
        // template:end signIn
    ];
}
