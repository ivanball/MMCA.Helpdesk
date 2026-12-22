using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Routing;
using MMCA.Common.API.Authorization;
using MMCA.Common.Shared.Auth.Permissions;
using MMCA.Helpdesk.Tickets.API.Controllers;

namespace MMCA.Helpdesk.Architecture.Tests.Tickets;

/// <summary>
/// With an issuer in the app, the Tickets API requires a signed-in caller: <see cref="TicketsController"/>
/// declares <c>[Authorize]</c> and opens no action, and <see cref="AuditHistoryController"/> drops its
/// <c>[AllowAnonymous]</c> so the framework base's <c>audit:view</c> gate applies. Read the way ASP.NET
/// Core composes endpoint metadata: the controller's attributes plus the action's, inherited included.
/// </summary>
public sealed class TicketsSignInRequiredTests
{
    [Fact]
    public void TicketsController_RequiresASignedInCaller() =>
        typeof(TicketsController).IsDefined(typeof(AuthorizeAttribute), inherit: false)
            // template:begin owner
            .Should().BeTrue("the ticket endpoints name the signed-in requester, so a visitor cannot reach them");

    // template:end owner
    [Fact]
    public void TicketsController_OpensNoAction() =>
        AnonymousActions(typeof(TicketsController)).Should().BeEmpty();

    [Fact]
    public void AuditHistoryController_IsNotAnonymous() =>
        AnonymousActions(typeof(AuditHistoryController)).Should().BeEmpty(
            "the change history is an administrator's read, gated by audit:view");

    [Fact]
    public void AuditHistoryController_KeepsTheAuditViewGate() =>
        typeof(AuditHistoryController).GetCustomAttributes(inherit: true).OfType<HasPermissionAttribute>()
            .Concat(typeof(AuditHistoryController).GetMethods(BindingFlags.Public | BindingFlags.Instance)
                .SelectMany(method => method.GetCustomAttributes(inherit: true).OfType<HasPermissionAttribute>()))
            .Select(attribute => attribute.Permission)
            .Should().Contain(AdministrationPermissions.ViewAuditTrail);

    private static List<string> AnonymousActions(Type controller)
    {
        var controllerOpen = controller.GetCustomAttributes(inherit: true).OfType<IAllowAnonymous>().Any();
        return
        [
            .. controller.GetMethods(BindingFlags.Public | BindingFlags.Instance)
                .Where(method => !method.IsDefined(typeof(NonActionAttribute), inherit: true)
                    && method.GetCustomAttributes(inherit: true).OfType<HttpMethodAttribute>().Any()
                    && (controllerOpen || method.GetCustomAttributes(inherit: true).OfType<IAllowAnonymous>().Any()))
                .Select(method => method.Name),
        ];
    }
}
