using MMCA.Common.Shared.Auth.Permissions;

namespace MMCA.Helpdesk.Identity.Shared.Users;

/// <summary>
/// The role grants the Identity module contributes to the host's permission registry
/// (<c>services.AddPermissions(IdentityPermissions.Grant)</c>). The token service bakes the signed-in
/// role's permissions into the access token, which is what the framework's
/// <c>[HasPermission]</c> gates read.
/// </summary>
public static class IdentityPermissions
{
    /// <summary>
    /// An Administrator reads the audit history (<see cref="AdministrationPermissions.ViewAuditTrail"/>)
    /// and manages the outbound webhook subscriptions (<see cref="AdministrationPermissions.ManageWebhooks"/>).
    /// A Member is granted neither: signing in is all a Member needs for the module's own endpoints.
    /// </summary>
    /// <param name="builder">The host's permission registry builder.</param>
    public static void Grant(PermissionRegistryBuilder builder)
    {
        ArgumentNullException.ThrowIfNull(builder);

        builder.Grant(UserRoleName.Administrator, AdministrationPermissions.ViewAuditTrail, AdministrationPermissions.ManageWebhooks);
    }
}
