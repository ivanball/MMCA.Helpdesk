namespace MMCA.Helpdesk.Architecture.Tests.Governance;

/// <summary>
/// Spanish-localization rule, driven by the shared <see cref="SpanishAccentTestsBase"/>: no
/// <c>*.es.resx</c> under this repo's <c>Source/</c> tree ships a common word with its accent or
/// n-tilde missing. The seed ships real Spanish resources (the two page pairs and the module error
/// resources, the same set <c>TranslationCompletenessTests</c> holds complete), so a generated app
/// starts with the gate on rather than finding the first unaccented string in front of a user.
/// </summary>
public sealed class SpanishAccentTests : SpanishAccentTestsBase
{
    protected override string ResourceRoot { get; } =
        Path.Combine(ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source");

    // Non-vacuous floor, matching TranslationCompletenessTests: the two page resources and the
    // module error resources each ship a Spanish sibling.
    protected override int MinimumResourceFileCount => 3;
}
