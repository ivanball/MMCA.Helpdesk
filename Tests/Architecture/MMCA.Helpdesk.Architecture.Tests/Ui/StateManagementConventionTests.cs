namespace MMCA.Helpdesk.Architecture.Tests.Ui;

/// <summary>
/// Per-circuit state (rubric section 19), driven by the shared
/// <see cref="StateManagementConventionTestsBase"/>: a Blazor Server host shares one process across
/// every circuit, so the UI assembly holds no mutable static field or settable static property, and no
/// <c>*StateService</c> or <c>*StateContainer</c> is registered as a singleton. The map registers the
/// UI host as the module's UI layer, which is what makes the first rule read real pages rather than
/// fail on an empty set. No static member is allowed today, so <c>AllowedStaticMembers</c> stays empty.
/// </summary>
public sealed class StateManagementConventionTests : StateManagementConventionTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}
