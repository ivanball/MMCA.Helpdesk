using MMCA.Helpdesk.Tickets.API;

namespace MMCA.Helpdesk.Architecture.Tests.Tickets;

/// <summary>
/// The module's <c>ModuleLoader</c> contract, driven by the shared <see cref="ModuleConformanceTestsBase{TModule}"/>:
/// its <c>Name</c> (the key <c>ModulesSettings</c> and every other module's <c>Dependencies</c> match on), its
/// dependencies and its <c>RequiresDependencies</c> flag. <c>TicketsModuleRegistrationTests</c> checks what
/// <c>Register</c> puts in the container; this pins how the loader finds, orders and disables the module.
/// A leaf module: no dependencies, the framework default for the flag, and no cross-module export, so the
/// disabled-stub fact keeps the base's empty default.
/// </summary>
public sealed class TicketsModuleTests : ModuleConformanceTestsBase<TicketsModule>
{
    protected override string ExpectedName => "Tickets";
}
