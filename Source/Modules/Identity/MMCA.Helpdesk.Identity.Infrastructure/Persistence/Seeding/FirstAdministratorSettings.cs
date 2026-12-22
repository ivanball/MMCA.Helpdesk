namespace MMCA.Helpdesk.Identity.Infrastructure.Persistence.Seeding;

/// <summary>
/// template:begin tenancySwap
/// The first administrator a new deployment creates (section <c>FirstAdministrator</c>). The email,
/// name and tenant are plain settings; the password is a secret and never ships in a settings file:
/// template:end tenancySwap
/// the local stack generates one (<c>FirstAdministrator__Password</c>), and a deployment sets it from
/// its secret store. Without an email or a password no account is made.
/// </summary>
public sealed class FirstAdministratorSettings
{
    /// <summary>The configuration section the settings bind from.</summary>
    public const string SectionName = "FirstAdministrator";

    /// <summary>Gets or sets the administrator's sign-in address.</summary>
    public string Email { get; set; } = string.Empty;

    /// <summary>Gets or sets the administrator's display name.</summary>
    public string Name { get; set; } = string.Empty;

    /// <summary>Gets or sets the administrator's first password (a secret).</summary>
    public string Password { get; set; } = string.Empty;
    // template:begin tenancy

    /// <summary>Gets or sets the tenant the administrator belongs to and administers.</summary>
    public string Tenant { get; set; } = string.Empty;
    // template:end tenancy
}
