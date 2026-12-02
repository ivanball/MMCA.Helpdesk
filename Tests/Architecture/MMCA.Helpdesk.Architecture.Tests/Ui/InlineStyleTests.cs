namespace MMCA.Helpdesk.Architecture.Tests.Ui;

/// <summary>
/// Design-system guard (rubric section 20), driven by the shared <see cref="InlineStyleTestsBase"/>:
/// no <c>.razor</c> file under <c>Source/</c> carries an inline style (<c>style=</c>, <c>Style=</c>,
/// <c>CellStyle=</c>, <c>HeaderStyle=</c> or any <c>*StyleFunc=</c>). Layout lives in MudBlazor utility
/// classes or a scoped <c>.razor.css</c> beside the component. No allow-list: a genuinely dynamic value
/// belongs in a class toggled from code or a CSS custom property.
/// </summary>
public sealed class InlineStyleTests : InlineStyleTestsBase
{
    protected override string RepoRoot { get; } = ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx");

    // The UI host's components (8 today). A floor of 5 proves the scan walked the UI tree, matching
    // LocalizedTextConventionTests.
    protected override int MinimumRazorFiles => 5;
}
