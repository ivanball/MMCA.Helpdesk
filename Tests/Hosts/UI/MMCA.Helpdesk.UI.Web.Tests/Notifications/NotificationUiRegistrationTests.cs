using AwesomeAssertions;
using Microsoft.AspNetCore.Components;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.UI.Components.Notifications;
using MMCA.Common.UI.Services.Notifications;
using MMCA.Helpdesk.UI.Web.Tests.Hosting;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.Notifications;

/// <summary>
/// The UI host registers the notification UI services (<c>AddNotificationUI()</c>): the hub client
/// and the shared notification state, and with them everything the framework's
/// <see cref="NotificationListener"/> injects, so the listener in the layout renders for a signed-in
/// person instead of failing the page. Read from the real host's container, booted in-process with no
/// API behind it; constructing the hub client opens no connection.
/// </summary>
public sealed class NotificationUiRegistrationTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    [Fact]
    public async Task Host_RegistersTheHubClient_AndTheNotificationState()
    {
        await using var scope = factory.Services.CreateAsyncScope();

        scope.ServiceProvider.GetService<NotificationHubService>().Should().NotBeNull(
            "the listener connects through the framework's hub client, which AddNotificationUI registers");
        scope.ServiceProvider.GetService<NotificationState>().Should().NotBeNull(
            "the listener and any later bell share the circuit's notification state, which AddNotificationUI registers");
    }

    /// <summary>
    /// Asked of the container's registrations rather than by resolving each one: some of them read
    /// the circuit's navigation state when constructed, which a request scope outside a circuit has
    /// not initialized.
    /// </summary>
    [Fact]
    public void Host_RegistersEverythingTheListenerInjects()
    {
        var registrations = factory.Services.GetRequiredService<IServiceProviderIsService>();

        var injected = typeof(NotificationListener)
            .GetProperties(System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.Public | System.Reflection.BindingFlags.NonPublic)
            .Where(property => property.IsDefined(typeof(InjectAttribute), inherit: true))
            .Select(property => property.PropertyType)
            .ToList();

        injected.Should().NotBeEmpty("the listener injects its services; with none found this check would pass without looking");
        injected.Where(service => !registrations.IsService(service))
            .Select(service => service.FullName)
            .Should().BeEmpty("a component whose injected service is not registered fails to render, and with it the layout");
    }
}
