using MMCA.Common.Shared.Auth.Permissions;
using MMCA.Helpdesk.Identity.Shared.Users;

namespace MMCA.Helpdesk.Architecture.Tests.Identity;

/// <summary>
/// The role grants the Identity module contributes (<see cref="IdentityPermissions.Grant"/>): an
/// Administrator holds the two administration permissions the app's endpoints declare,
/// <c>audit:view</c> (the change history) and <c>webhooks:manage</c> (the webhook subscriptions); a
/// Member holds neither.
/// </summary>
public sealed class IdentityRoleGrantTests
{
    private readonly PermissionRegistry _grants = Build();

    [Fact]
    public void RoleNames_AreAdministratorAndMember()
    {
        UserRoleName.Administrator.Should().Be("Administrator");
        UserRoleName.Member.Should().Be("Member");
    }

    [Fact]
    public void Administrator_HoldsAuditViewAndWebhooksManage() =>
        _grants.GetPermissions(UserRoleName.Administrator)
            .Should().Contain([AdministrationPermissions.ViewAuditTrail, AdministrationPermissions.ManageWebhooks]);

    [Fact]
    public void Member_HoldsNeither()
    {
        var member = _grants.GetPermissions(UserRoleName.Member);

        member.Should().NotContain(AdministrationPermissions.ViewAuditTrail);
        member.Should().NotContain(AdministrationPermissions.ManageWebhooks);
        _grants.HasPermission([UserRoleName.Member], AdministrationPermissions.ViewAuditTrail).Should().BeFalse();
        _grants.HasPermission([UserRoleName.Member], AdministrationPermissions.ManageWebhooks).Should().BeFalse();
    }

    private static PermissionRegistry Build()
    {
        var builder = new PermissionRegistryBuilder();
        IdentityPermissions.Grant(builder);
        return builder.Build();
    }
}
