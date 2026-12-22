using System.Text.RegularExpressions;

namespace MMCA.Helpdesk.Architecture.Tests.Identity;

/// <summary>
/// The API host's sign-in wiring, read from <c>Source/Hosts/MMCA.Helpdesk.Web/Program.cs</c> with its
/// code notes removed, so no host starts: with no external authority configured the host now validates
/// its own tokens through the framework's <c>AddCommonAuthentication(configuration)</c> instead of the
/// bare scheme, contributes the Identity role grants through <c>AddPermissions(IdentityPermissions.Grant)</c>,
/// and loads the Identity module beside the existing one. The integration tier proves the same wiring
/// end to end (a token is accepted, a missing one gets 401).
/// </summary>
public sealed partial class SignInHostWiringTests
{
    private static readonly string ProgramFile = Path.Combine(
        ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosts", "MMCA.Helpdesk.Web", "Program.cs");

    [Fact]
    public void ApiHost_ValidatesItsOwnTokens_ThroughTheFrameworkAuthentication() =>
        Code().Should().MatchRegex(
            @"AddCommonAuthentication\(\s*\w+(\.\w+)*\s*\)",
            "the host issues HS256 tokens and must validate them with the same Jwt settings");

    [Fact]
    public void ApiHost_NoLongerRegistersTheBareScheme() =>
        BareAuthentication.IsMatch(Code()).Should().BeFalse(
            "a bare AddAuthentication() registers no scheme that can read a bearer token, so every signed call would be refused");

    [Fact]
    public void ApiHost_ContributesTheIdentityRoleGrants() =>
        Code().Should().MatchRegex(
            @"AddPermissions\(\s*IdentityPermissions\.Grant\s*\)",
            "without the grants an Administrator's token carries no audit:view or webhooks:manage");

    [Fact]
    public void ApiHost_LoadsTheIdentityModule() =>
        Code().Should().MatchRegex(@"typeof\(\s*(\w+\.)*IdentityModule\s*\)\.Assembly", "ModuleLoader discovers a module only in the assemblies the host hands it");

    private static string Code()
    {
        File.Exists(ProgramFile).Should().BeTrue($"the API host's entry point is read from {ProgramFile}");
        var text = File.ReadAllText(ProgramFile);
        return LineNote.Replace(BlockNote.Replace(text, string.Empty), string.Empty);
    }

    [GeneratedRegex(@"\.AddAuthentication\(\s*\)", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex BareAuthentication { get; }

    [GeneratedRegex(@"/\*.*?\*/", RegexOptions.Singleline, matchTimeoutMilliseconds: 1000)]
    private static partial Regex BlockNote { get; }

    [GeneratedRegex(@"//[^\r\n]*", RegexOptions.None, matchTimeoutMilliseconds: 1000)]
    private static partial Regex LineNote { get; }
}
