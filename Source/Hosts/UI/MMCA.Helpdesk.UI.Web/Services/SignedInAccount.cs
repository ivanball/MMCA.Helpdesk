using Microsoft.AspNetCore.Components.Authorization;
using MMCA.Common.Shared.Auth;

namespace MMCA.Helpdesk.UI.Web.Services;

/// <summary>
/// The account a page acts for: the signed-in person, read from the cascading authentication state the
/// router provides (the <c>sub</c> claim of their access token).
/// </summary>
internal static class SignedInAccount
{
    /// <summary>
    /// Reads the signed-in account's id. A visitor has none and gets 0, which names no account; the
    /// pages that ask are <c>[Authorize]</c>, so a visitor never reaches the call in the running app,
    /// and the API refuses a call that carries no token whatever it sends.
    /// </summary>
    /// <param name="authenticationState">The page's cascading authentication state.</param>
    /// <returns>The account id, or 0 for a visitor.</returns>
    internal static async Task<int> IdAsync(Task<AuthenticationState>? authenticationState)
    {
        if (authenticationState is null)
        {
            return 0;
        }

        var state = await authenticationState;
        return state.User.GetUserId() ?? 0;
    }
}
