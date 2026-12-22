using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.Application.Interfaces.Events;
using MMCA.Common.Azure;
using MMCA.Common.Infrastructure;
using MMCA.Common.Infrastructure.Messaging.Broker;
using MMCA.Common.Infrastructure.Messaging.Transports;

namespace MMCA.Helpdesk.Architecture.Tests.Messaging;

/// <summary>
/// The broker arrives as configuration only: the local stack and the deploy recipe supply
/// <c>MessageBus:Provider</c>, and the API host's own settings never do. So the same host
/// registrations, started with no provider (the headless tests, the integration tier, a bare
/// <c>dotnet run</c>), keep the in-process bus: the broker call changes nothing and never asks the
/// host's declarations for a consumer.
/// </summary>
public sealed class BrokerInProcessTests
{
    private static readonly string ApiHostDirectory = Path.Combine(
        ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx"), "Source", "Hosts", BrokerHostComposition.HostAssemblyName);

    [Fact]
    public void ApiHost_WithoutAProvider_KeepsTheInProcessBus_BesideTheServiceBusTransport()
    {
        var (services, failure) = BrokerHostComposition.Compose(new Dictionary<string, string?>(StringComparer.Ordinal));

        failure.Should().BeNull("the host composes with no broker configured, but it threw: {0}", failure?.Message);
        services.Should().NotBeNull("the composition must reach the host build");

        services!.Where(descriptor => descriptor.ServiceType == typeof(IBrokerTransport))
            .Select(descriptor => descriptor.ImplementationInstance)
            .OfType<IBrokerTransport>()
            .Select(transport => transport.Name)
            .Should().Contain(
                BrokerHostComposition.ServiceBusProvider,
                "these are the same registrations a broker run makes: the adapter is registered and simply not selected");
        services.Should().NotContain(
            descriptor => descriptor.ServiceType == typeof(BrokerTopology),
            "with no MessageBus:Provider the broker call returns without registering anything");

        var eventBus = BrokerHostComposition.Resolved(services, typeof(IEventBus));
        eventBus.Should().NotBeNull("the host registers an event bus");
        (eventBus!.ImplementationType?.Name).Should().Be(
            "InProcessEventBus",
            "the headless tests and the integration tier publish and handle integration events in-process");
    }

    [Fact]
    public void BrokerCall_WithoutAProvider_ChangesNothing_AndDeclaresNothing()
    {
        var declarations = BrokerHostComposition.Declarations();
        var asked = 0;

        var services = new ServiceCollection();
        services.AddAzureServiceBusTransport();
        var before = services.Count;
        services.AddBrokerMessaging(
            new ConfigurationBuilder().Build(),
            consumers =>
            {
                asked++;
                declarations(consumers);
            });

        services.Should().HaveCount(before, "AddBrokerMessaging with no provider leaves the container as it found it");
        asked.Should().Be(0, "the declarations are read only when a broker is configured");
    }

    [Fact]
    public void NoApiHostSettingsFile_NamesABrokerProvider()
    {
        var files = Directory.GetFiles(ApiHostDirectory, "appsettings*.json", SearchOption.TopDirectoryOnly).Order(StringComparer.Ordinal).ToList();
        files.Select(Path.GetFileName).Should().Contain("appsettings.json", "the API host's base settings must be read, or this test passes having read nothing");

        var offenders = new List<string>();
        foreach (var file in files)
        {
            var settings = new ConfigurationBuilder().AddJsonFile(file, optional: false, reloadOnChange: false).Build();
            if (!string.IsNullOrWhiteSpace(settings["MessageBus:Provider"]))
            {
                offenders.Add(Path.GetFileName(file));
            }
        }

        var launch = Path.Combine(ApiHostDirectory, "Properties", "launchSettings.json");
        if (File.Exists(launch))
        {
            var profiles = new ConfigurationBuilder().AddJsonFile(launch, optional: false, reloadOnChange: false).Build().GetSection("profiles");
            offenders.AddRange(profiles.GetChildren()
                .Where(profile => !string.IsNullOrWhiteSpace(profile["environmentVariables:MessageBus__Provider"]))
                .Select(profile => $"launchSettings.json ({profile.Key})"));
        }

        offenders.Should().BeEmpty(
            "the provider comes from the local stack or the deploy recipe, so a host started with neither stays in-process: {0}",
            string.Join("; ", offenders));
    }
}
