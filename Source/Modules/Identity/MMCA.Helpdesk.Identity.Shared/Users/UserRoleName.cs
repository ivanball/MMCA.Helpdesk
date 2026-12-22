namespace MMCA.Helpdesk.Identity.Shared.Users;

/// <summary>
/// The role names an account can hold. The access token carries the name, and the permission grants
/// (<see cref="IdentityPermissions"/>) are keyed by it, so the domain's <c>UserRole</c> members use
/// these exact strings.
/// </summary>
public static class UserRoleName
{
    /// <summary>Runs the organisation's workspace: reads the audit history and manages the webhooks.</summary>
    public const string Administrator = "Administrator";

    /// <summary>Everyone else: a person who registered themselves.</summary>
    public const string Member = "Member";
}
