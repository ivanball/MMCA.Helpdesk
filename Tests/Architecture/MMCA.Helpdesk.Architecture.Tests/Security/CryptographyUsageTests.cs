namespace MMCA.Helpdesk.Architecture.Tests.Security;

/// <summary>
/// Key-holding cryptography inventory, driven by the shared <see cref="CryptographyUsageTestsBase"/>:
/// no module type names a restricted primitive (RSA, ECDSA, the HMAC and AES families, PBKDF2, HKDF,
/// the post-quantum key types, certificate private keys) unless it is listed below. The map declares a
/// module, so the scan reads the module layers only; the framework's own key uses are inventoried by
/// MMCA.Common's subclass, not restated here.
/// </summary>
/// <remarks>
/// The list is empty because no module type holds a key, and that is the state the gate defends: the
/// first type that does has to be added here, with a line saying why, so the inventory of what to
/// revisit when an algorithm or key size must change cannot drift.
/// </remarks>
public sealed class CryptographyUsageTests : CryptographyUsageTestsBase
{
    protected override IArchitectureMap Map { get; } = new HelpdeskArchitectureMap();

    protected override IReadOnlyCollection<string> AllowedCryptographyUsers => [];
}
