namespace MMCA.Helpdesk.Architecture.Tests;

/// <summary>
/// Keeps the framework-table flags of every design-time factory in step with the API host's settings:
/// when the two disagree, the next scaffolded migration adds or drops a table the running model does not
/// have, and nothing fails until a database is migrated. The rule is the framework's; this class names
/// the migrations projects and the flags. Each project named here also needs a build-order-only
/// reference in this test project, so the build output the rule loads is never stale.
/// </summary>
public sealed class DesignTimeFactoryHostSettingsTests : DesignTimeFactoryHostSettingsTestsBase
{
    private const string ApiHost = "Source/Hosts/MMCA.Helpdesk.Web";

    protected override string RepoRoot => ArchitectureMapBase.FindRepoRoot("MMCA.Helpdesk.slnx");

    // template:begin webhooks
    protected override IReadOnlyList<DesignTimeFactoryFlag> Flags => [.. base.Flags, DesignTimeFactoryFlag.Webhooks];

    // template:end webhooks
    // template:begin noWebhooks
    /// <summary>
    /// The one flag the factory keeps ahead of the host on purpose. The design-time factory maps the
    /// webhook subscription table whatever <c>Webhooks:Enabled</c> says, so the migrations create it
    /// and switching the feature on later is a settings change rather than a migration. The running
    /// model leaves the table out while the feature is off (the framework maps it for an enabled host
    /// only), and the host suppresses the pending-model-changes check, so the extra table is inert.
    /// </summary>
    [Fact]
    public void Factory_MapsTheWebhookTable_SoSwitchingWebhooksOnNeedsNoMigration() =>
        FactoryMaps("Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets", DesignTimeFactoryFlag.Webhooks).Should().BeTrue(
            "EnableWebhooks stays on in the design-time factory, so the table exists before the feature is switched on");

    // template:end noWebhooks
    protected override IReadOnlyList<(string MigrationsProject, string Host)> MigrationsProjects =>
    [
        ("Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Tickets", ApiHost),
        // template:begin signIn
        ("Source/Hosting/MMCA.Helpdesk.Migrations.SqlServer.Identity", ApiHost),
        // template:end signIn
    ];
}
