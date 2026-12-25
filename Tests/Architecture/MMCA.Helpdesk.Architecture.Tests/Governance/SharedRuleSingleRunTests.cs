namespace MMCA.Helpdesk.Architecture.Tests.Governance;

/// <summary>
/// Each shared rule runs once over this repo's map. A subclass that supplies only the map runs every
/// fact of its base as the base ships it, so a second subclass of the same base repeats those facts
/// and gives one rule two places to configure. Two subclasses are fine when each one narrows the rule
/// to its own subject, as the per-module conformance tests do.
/// </summary>
public sealed class SharedRuleSingleRunTests
{
    [Fact]
    public void ASharedRule_IsNotRunASecondTimeOverTheSameMap()
    {
        Type[] ruleClasses =
        [
            .. typeof(SharedRuleSingleRunTests).Assembly.GetTypes()
                .Where(type => type is { IsClass: true, IsAbstract: false } && IsSharedRule(type.BaseType)),
        ];
        ruleClasses.Should().Contain(type => SuppliesOnlyTheMap(type), "the scan must read this repo's own rule classes");

        var repeated = ruleClasses
            .GroupBy(type => type.BaseType!, (rule, classes) => (Rule: rule, Classes: classes.ToList()))
            .Where(group => group.Classes.Count > 1 && group.Classes.Exists(SuppliesOnlyTheMap))
            .Select(group => $"{group.Rule.Name}: {string.Join(", ", group.Classes.Select(type => type.FullName).Order(StringComparer.Ordinal))}")
            .ToList();

        repeated.Should().BeEmpty("a second subclass over the same map runs the same facts again");
    }

    private static bool IsSharedRule(Type? type) =>
        type is { IsAbstract: true } && type.Assembly == typeof(IArchitectureMap).Assembly;

    private static bool SuppliesOnlyTheMap(Type type) =>
        type.GetProperties(BindingFlags.Instance | BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly)
            .Select(property => property.Name).SequenceEqual(["Map"], StringComparer.Ordinal)
        && type.GetMethods(BindingFlags.Instance | BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly)
            .All(method => method.IsSpecialName);
}
