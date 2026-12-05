using MMCA.Common.Testing.Fixtures;

namespace MMCA.Helpdesk.UI.Web.Tests.Hosting;

/// <summary>
/// Boots the real UI host in-process with the environment pinned to <c>Production</c>, which is where
/// the branches worth testing live (HSTS emission, the production exception handler). The host owns no
/// database and no broker: it reaches the API over HTTP, and nothing these tests request calls it, so
/// the boot needs no other service. Its own <c>appsettings.json</c> supplies the API address and the
/// tenant it requires at startup.
/// </summary>
public sealed class HelpdeskUiHostApplicationFactory : ProductionHostApplicationFactory<Program>;
