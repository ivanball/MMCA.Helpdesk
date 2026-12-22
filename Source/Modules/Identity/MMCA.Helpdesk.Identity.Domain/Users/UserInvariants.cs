using MMCA.Common.Domain.Invariants;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.ValueObjects.Contact;

namespace MMCA.Helpdesk.Identity.Domain.Users;

/// <summary>
/// The account's own rules. Every code starts with <c>User.</c>, the aggregate's name.
/// </summary>
public static class UserInvariants
{
    /// <summary>The longest display name an account keeps.</summary>
    public const int NameMaxLength = 200;

    /// <summary>The longest email address an account keeps (the RFC 5321 path limit).</summary>
    public const int EmailMaxLength = 254;

    /// <summary>EnsureEmailIsValid: present and a well-formed address, normalized to lower case.</summary>
    /// <param name="email">The address as typed.</param>
    /// <param name="source">The calling member.</param>
    /// <returns>The normalized address, or the refusal.</returns>
    public static Result<Email> EnsureEmailIsValid(string? email, string source)
    {
        var trimmed = email?.Trim() ?? string.Empty;
        if (trimmed.Length == 0)
        {
            return Result.Failure<Email>(Error.Invariant("User.Email.Empty", "The email address cannot be empty.", source, nameof(User.Email)));
        }

        var created = Email.Create(trimmed);
        return created.IsSuccess && trimmed.Length <= EmailMaxLength
            ? created
            : Result.Failure<Email>(Error.Invariant("User.Email.Invalid", "The email address is not valid.", source, nameof(User.Email)));
    }

    /// <summary>EnsureNameIsValid: present and no longer than <see cref="NameMaxLength"/> characters.</summary>
    /// <param name="name">The display name.</param>
    /// <param name="source">The calling member.</param>
    /// <returns>A success, or every refusal.</returns>
    public static Result EnsureNameIsValid(string? name, string source) =>
        Result.Combine(
            CommonInvariants.EnsureStringIsNotEmpty(name ?? string.Empty, "User.Name.Empty", "The name cannot be empty.", source, nameof(User.Name)),
            CommonInvariants.EnsureStringMaxLength(name?.Trim(), NameMaxLength, "User.Name.TooLong", "The name cannot exceed 200 characters.", source, nameof(User.Name)));
}
