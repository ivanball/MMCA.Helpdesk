namespace MMCA.Helpdesk.Architecture.Tests.Cqrs;

/// <summary>
/// Validation wire-code gate, driven by the shared <see cref="ValidationErrorCodeTestsBase"/>: no
/// validation error code a client receives is a FluentValidation default (a validator class name such
/// as <c>NotEmptyValidator</c>). The framework's <c>ToErrors</c> already rewrites a default code to
/// <c>{PropertyPath}.{Rule}</c>, so this fails only on a hand-written code ending in <c>Validator</c>
/// or a read of <c>ValidationFailure.ErrorCode</c> that forwards the raw code.
/// </summary>
public sealed class ValidationErrorCodeTests : ValidationErrorCodeTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();
}
