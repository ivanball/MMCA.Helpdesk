namespace MMCA.Helpdesk.Architecture.Tests.Layout;

/// <summary>
/// Source-file length rule, driven by the shared <see cref="SourceFileLengthTestsBase"/>: no hand-written
/// <c>.cs</c> file under this repo's <c>Source/</c> tree holds more than 400 lines, with no baseline:
/// no source file was over the cap when the rule was adopted, so any file over it fails.
/// </summary>
public sealed class SourceFileLengthTests : SourceFileLengthTestsBase
{
    private static readonly string Root = ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx");

    protected override string RepoRoot => Root;
}
