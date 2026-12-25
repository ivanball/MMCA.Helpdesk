using MMCA.Common.UI.Services.Preferences;

namespace MMCA.Helpdesk.UI.Web.Hosting;

/// <summary>
/// Answers "nothing stored" for every user: this API has no <c>auth/preferences</c> endpoint, so theme and
/// language live in the browser only and a sign-in leaves them as they are.
/// </summary>
internal sealed class BrowserOnlyPreferenceReader : IUserPreferenceReader
{
    /// <inheritdoc />
    public Task<UserPreferences> GetAsync(CancellationToken cancellationToken = default) =>
        Task.FromResult(new UserPreferences(null, null));
}
