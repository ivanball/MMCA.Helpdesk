using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.FeatureManagement;
using MMCA.Common.Application;
using MMCA.Common.Application.Interfaces;
using MMCA.Common.Application.Interfaces.Infrastructure.Auth;
using MMCA.Common.Application.Interfaces.Infrastructure.Persistence;
using MMCA.Common.Application.UseCases.Crud;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.Auth.Permissions;
using MMCA.Common.Testing.Conformance;
using MMCA.Helpdesk.Tickets.Application;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.GetById;
using MMCA.Helpdesk.Tickets.Domain.Tickets;
using MMCA.Helpdesk.Tickets.Shared.Tickets;
using Moq;

namespace MMCA.Helpdesk.Architecture.Tests;

/// <summary>
/// Runtime fitness function for the ADR-014 decorator pipeline, exercised against a real Tickets
/// command/query pair (the framework's generic update command over the Ticket aggregate, and
/// <see cref="GetTicketByIdQuery"/>): it
/// builds this seed's genuine registration sequence through <c>AddMmcaApplicationPipeline</c> (the
/// module registration first, <c>AddApplicationDecorators()</c> LAST, which is the one load-bearing
/// ordering in the host) and asserts the resolved object graph nests the decorators in exactly the
/// documented order.
/// <para>
/// The seed's host composes that sequence the same way in <c>Web/Program.cs</c>. The composed call
/// seals the pipeline, so a handler registered after it throws; what it cannot catch is a
/// regression in the helper's own ordering or in the decorator registration order, which only
/// this test would notice, and the damage is silent. The host opts into query caching
/// (<c>AddQueryCaching()</c>, ADR-026), so <see cref="UsesQueryCaching"/> is true and the caching pair
/// is expected in both chains.
/// </para>
/// </summary>
public sealed class DecoratorPipelineOrderTests
    : DecoratorPipelineOrderTestsBase<
        UpdateEntityCommand<Ticket, TicketUpdateRequest, TicketIdentifierType>,
        Result<TicketDTO>,
        GetTicketByIdQuery,
        Result<TicketDTO>>
{
    /// <summary>The host calls <c>AddQueryCaching()</c>, so the caching decorators are part of both chains.</summary>
    protected override bool UsesQueryCaching => true;

    protected override void ConfigureServices(IServiceCollection services)
    {
        ArgumentNullException.ThrowIfNull(services);

        // Test doubles for the decorator constructor dependencies. Registered first so the real
        // sequence below can still override any of them.
        services.AddSingleton(Mock.Of<IFeatureManager>());
        services.AddSingleton(Mock.Of<ICorrelationContext>());
        services.AddSingleton(Mock.Of<ICacheService>());
        services.AddScoped(_ => Mock.Of<IUnitOfWork>());
        services.AddSingleton(typeof(ILogger<>), typeof(NullLogger<>));
        services.AddSingleton(Mock.Of<ICurrentUserService>());
        services.AddSingleton(Mock.Of<IPermissionRegistry>());

        // The host's query caching opt-in, made before the pipeline exactly as Program.cs makes it.
        services.AddQueryCaching();

        // The real registration sequence, composed the way the host composes it:
        // AddMmcaApplicationPipeline runs AddApplication() first, then the Tickets module's own
        // registration (its convention scan registers GetTicketByIdHandler, the update applier and
        // the DTO mappers, and AddEntityCrud closes the generic write side over them), then
        // AddApplicationDecorators() last, and seals the collection. Written as the composed call
        // rather than the three hand-sequenced ones so this fitness function exercises the same
        // helper the host does: a regression in the helper's ordering would surface here as a wrong
        // nesting, not just as a startup failure nobody runs.
        services.AddMmcaApplicationPipeline(pipeline => pipeline
            .Register(s => s.AddModuleTicketsApplication())
            // The host's webhook delivery handler (item 35) registers inside the pipeline too, so the
            // whole-set check below covers it the way the host composes it.
            .AddWebhookDelivery());
    }

    [Fact]
    public void ComposedPipeline_LeavesNoHandlerUndecorated()
    {
        // Arrange: the same sequence the host runs, over the Tickets module's whole handler set.
        var services = new ServiceCollection();
        ConfigureServices(services);

        // Act + Assert: the framework's own registration-shape check. The nesting assertions in the
        // base class prove ONE command and ONE query are wrapped correctly; this proves no handler in
        // the module escaped the pipeline, which is the failure mode that ships silently (an unwrapped
        // handler runs with no feature gate, authorization, validation or transaction, and nothing
        // throws at startup to say so).
        services.VerifyDecoratorPipeline();
    }
}
