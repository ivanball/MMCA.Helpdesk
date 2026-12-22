namespace MMCA.Helpdesk.Architecture.Tests.Ui;

/// <summary>
/// Every routable page under <c>Source/</c> gives the document exactly one level-one heading, so screen
/// readers can jump to it, axe's <c>page-has-heading-one</c> rule passes (WCAG 2.1 AA, rubric section 20),
/// and the router's focus-on-navigation (<c>Selector="h1"</c> in <c>Routes.razor</c>) always has a target.
/// The rule lives in MMCA.Common's <see cref="PageHeadingTestsBase"/>. Both pages carry their own
/// <c>MudText HtmlTag="h1"</c>; <c>PageHeading</c> sets only the browser-tab text, renders no h1, and is
/// therefore not a heading component. (Mirrors MMCA.ADC and MMCA.Store.)
/// </summary>
public sealed class PageHeadingTests : PageHeadingTestsBase
{
    protected override string RepoRoot { get; } = ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx");

    // The list page and the detail page: both routable pages the seed ships.
    protected override int MinimumRoutablePages => 2;

    // template:begin signIn
    // The sign-in and register routes are thin wrappers over the framework's own pages, and those
    // components render the h1 themselves, so a wrapper must carry none of its own.
    protected override IReadOnlyCollection<string> HeadingComponents => [.. FrameworkHeadingComponents, "Login", "Register"];
    // template:end signIn
}
