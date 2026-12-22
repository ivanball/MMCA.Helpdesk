using System.Text.Json.Serialization;
using MMCA.Common.Shared.ValueObjects;

namespace MMCA.Helpdesk.Identity.Domain.Users;

/// <summary>
/// The statuses of an account (ADR-104). An account starts <see cref="Active"/> and signs in only
/// while it stays so; <see cref="Deactivated"/> keeps the row (and its history) but refuses every
/// sign-in and refresh.
/// </summary>
[JsonConverter(typeof(EnumerationJsonConverterFactory))]
public sealed class UserLifecycle : Enumeration<UserLifecycle>
{
    /// <summary>The account signs in.</summary>
    public static readonly UserLifecycle Active = new(0, "Active");

    /// <summary>The account is kept but can no longer sign in.</summary>
    public static readonly UserLifecycle Deactivated = new(1, "Deactivated");

    private UserLifecycle(int value, string name)
        : base(value, name)
    {
    }
}
