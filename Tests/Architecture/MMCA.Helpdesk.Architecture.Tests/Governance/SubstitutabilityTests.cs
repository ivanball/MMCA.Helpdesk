namespace MMCA.Helpdesk.Architecture.Tests.Governance;

/// <summary>
/// Liskov substitutability, driven by the shared <see cref="SubstitutabilityTestsBase"/>: no override
/// of a base-class member and no interface implementation in the module layers throws
/// <c>NotSupportedException</c> or <c>NotImplementedException</c>. A subtype that refuses an
/// operation its abstraction promises breaks every caller that substitutes it in, and only at run
/// time. No module member refuses one today, so <c>ExcludedMembers</c> stays empty; an entry is a
/// reviewed decision with a reason beside it, never a way to quiet the rule.
/// </summary>
public sealed class SubstitutabilityTests : SubstitutabilityTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}
