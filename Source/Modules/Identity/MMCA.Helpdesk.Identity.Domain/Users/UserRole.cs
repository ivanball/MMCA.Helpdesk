using System.Text.Json.Serialization;
using MMCA.Common.Shared.ValueObjects;
using MMCA.Helpdesk.Identity.Shared.Users;

namespace MMCA.Helpdesk.Identity.Domain.Users;

/// <summary>
/// What an account may do, as a smart enumeration (ADR-104). The member name is the role the access
/// token carries, so each one is the matching <see cref="UserRoleName"/> constant, the key the
/// permission grants use.
/// </summary>
[JsonConverter(typeof(EnumerationJsonConverterFactory))]
public sealed class UserRole : Enumeration<UserRole>
{
    /// <summary>A person who registered themselves.</summary>
    public static readonly UserRole Member = new(0, UserRoleName.Member);

    /// <summary>The person who runs the organisation's workspace; the first one is seeded at start-up.</summary>
    public static readonly UserRole Administrator = new(1, UserRoleName.Administrator);

    private UserRole(int value, string name)
        : base(value, name)
    {
    }
}
