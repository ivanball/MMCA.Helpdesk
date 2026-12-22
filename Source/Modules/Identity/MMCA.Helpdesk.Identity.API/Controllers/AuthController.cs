using Asp.Versioning;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using MMCA.Common.API.Controllers;
using MMCA.Common.Application.Auth;
using MMCA.Common.Application.Interfaces.Infrastructure.Auth;
using MMCA.Common.Shared.Auth.Requests;
using MMCA.Common.Shared.Auth.Responses;

namespace MMCA.Helpdesk.Identity.API.Controllers;

/// <summary>
/// Registration, sign-in and sessions, on the framework's authentication controller over the module's
/// <c>IdentityAuthenticationService</c>. A visitor registers (<c>POST Auth/register</c>), signs in
/// (<c>POST Auth/login</c>) and refreshes a token (<c>POST Auth/refresh</c>): each is overridden here
/// only to state its <c>[AllowAnonymous]</c> where the allow-list sees it. The session end the base
/// declares takes the refresh token itself as its credential; every other session action needs a
/// signed-in caller.
/// </summary>
[ApiController]
[Route("Auth")]
[ApiVersion("1.0")]
[Authorize]
public sealed class AuthController(
    IAuthenticationService authenticationService,
    ICurrentUserService currentUserService)
    : AuthControllerBase(authenticationService, currentUserService)
{
    /// <summary>A visitor opens a Member account and is signed in.</summary>
    /// <inheritdoc />
    [AllowAnonymous]
    public override Task<ActionResult<AuthenticationResponse>> RegisterAsync(
        [FromBody] RegisterRequest request,
        CancellationToken cancellationToken) =>
        base.RegisterAsync(request, cancellationToken);

    /// <summary>A person signs in with their email address and password.</summary>
    /// <inheritdoc />
    [AllowAnonymous]
    public override Task<ActionResult<AuthenticationResponse>> LoginAsync(
        [FromBody] LoginRequest request,
        CancellationToken cancellationToken) =>
        base.LoginAsync(request, cancellationToken);

    /// <summary>A signed-in session trades its refresh token for a new pair.</summary>
    /// <inheritdoc />
    [AllowAnonymous]
    public override Task<ActionResult<AuthenticationResponse>> RefreshAsync(
        [FromBody] RefreshTokenRequest request,
        CancellationToken cancellationToken) =>
        base.RefreshAsync(request, cancellationToken);
}
