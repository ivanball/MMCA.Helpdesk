namespace MMCA.Helpdesk.Architecture.Tests.Governance.Deployment;

/// <summary>
/// Web-assets restore rule, driven by the shared <see cref="WebAssetsRestoreTestsBase"/>. This repo
/// commits no lock files, so no project is in scope today; the subclass keeps the rule armed for the
/// day a scaffolded app (or this repo) turns locked restore on.
/// </summary>
public sealed class WebAssetsRestoreTests : WebAssetsRestoreTestsBase
{
    protected override string RepoRoot { get; } = ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx");
}
