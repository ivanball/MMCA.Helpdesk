using System.Security.Cryptography;
using AwesomeAssertions;
using MMCA.Helpdesk.Identity.Domain.Users;
using MMCA.Helpdesk.Identity.Shared.Users;

namespace MMCA.Helpdesk.Identity.Domain.Tests.Users;

/// <summary>
/// The sign-in account aggregate: what <see cref="User.Create"/> accepts and refuses, and the two
/// state changes it offers (a new password, deactivation).
/// </summary>
public sealed class UserTests
{
    private const string ValidEmail = "first.person@example.test";
    private const string ValidName = "First Person";

    [Fact]
    public void Create_WithValidData_ReturnsAnActiveAccount()
    {
        var result = User.Create(id: null, ValidEmail, ValidName, UserRole.Member);

        result.IsSuccess.Should().BeTrue();
        var user = result.Value!;
        user.Email.Value.Should().Be(ValidEmail);
        user.Name.Should().Be(ValidName);
        user.Role.Should().Be(UserRole.Member);
        user.Status.Should().Be(UserLifecycle.Active, "a new account can sign in until it is deactivated");
    }

    [Fact]
    public void Create_AsAdministrator_KeepsTheRole()
    {
        var result = User.Create(id: null, ValidEmail, ValidName, UserRole.Administrator);

        result.IsSuccess.Should().BeTrue();
        result.Value!.Role.Should().Be(UserRole.Administrator);
    }

    [Fact]
    public void Create_WithAnId_KeepsTheId()
    {
        var result = User.Create(id: 7, ValidEmail, ValidName, UserRole.Member);

        result.IsSuccess.Should().BeTrue();
        result.Value!.Id.Should().Be(7);
    }

    [Fact]
    public void Create_NormalizesTheEmailToLowerCase()
    {
        var result = User.Create(id: null, "  First.Person@Example.TEST ", ValidName, UserRole.Member);

        result.IsSuccess.Should().BeTrue();
        result.Value!.Email.Value.Should().Be(ValidEmail, "the email is the sign-in key, so two spellings of one address are one account");
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    public void Create_WithoutAnEmail_IsRefused(string email)
    {
        var result = User.Create(id: null, email, ValidName, UserRole.Member);

        result.IsFailure.Should().BeTrue();
        result.Errors.Should().Contain(e => e.Code == "User.Email.Empty");
    }

    [Theory]
    [InlineData("not-an-address")]
    [InlineData("missing-domain@")]
    [InlineData("@missing-local.test")]
    public void Create_WithAMalformedEmail_IsRefused(string email)
    {
        var result = User.Create(id: null, email, ValidName, UserRole.Member);

        result.IsFailure.Should().BeTrue();
        result.Errors.Should().Contain(e => e.Code == "User.Email.Invalid");
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    public void Create_WithoutAName_IsRefused(string name)
    {
        var result = User.Create(id: null, ValidEmail, name, UserRole.Member);

        result.IsFailure.Should().BeTrue();
        result.Errors.Should().Contain(e => e.Code == "User.Name.Empty");
    }

    [Fact]
    public void Create_WithANameOf200Characters_IsAccepted()
    {
        var result = User.Create(id: null, ValidEmail, new string('n', 200), UserRole.Member);

        result.IsSuccess.Should().BeTrue("200 characters is the limit, not past it");
    }

    [Fact]
    public void Create_WithANameOver200Characters_IsRefused()
    {
        var result = User.Create(id: null, ValidEmail, new string('n', 201), UserRole.Member);

        result.IsFailure.Should().BeTrue();
        result.Errors.Should().Contain(e => e.Code == "User.Name.TooLong");
    }

    [Fact]
    public void Create_WithEveryFieldWrong_ReportsEachRule()
    {
        var result = User.Create(id: null, string.Empty, string.Empty, UserRole.Member);

        result.IsFailure.Should().BeTrue();
        result.Errors.Select(e => e.Code).Should().Contain(["User.Email.Empty", "User.Name.Empty"],
            "the invariants are combined, so a caller sees every refusal at once");
    }

    [Fact]
    public void Create_DoesNotRaiseDomainEvent()
    {
        // Nothing listens for a new account, so Create raises nothing (the same rule the first module's
        // aggregate tests state); registering is announced by the sign-in tokens, not by an event.
        var result = User.Create(id: null, ValidEmail, ValidName, UserRole.Member);

        result.IsSuccess.Should().BeTrue();
        result.Value!.DomainEvents.Should().BeEmpty();
    }

    [Fact]
    public void ChangePassword_StoresTheHashAndTheSalt()
    {
        var user = NewMember();
        var hash = RandomNumberGenerator.GetBytes(32);
        var salt = RandomNumberGenerator.GetBytes(16);

        var result = user.ChangePassword(hash, salt);

        result.IsSuccess.Should().BeTrue();
        user.PasswordHash.Should().Equal(hash);
        user.PasswordSalt.Should().Equal(salt);
    }

    [Fact]
    public void ChangePassword_ReplacesAnEarlierPassword()
    {
        var user = NewMember();
        user.ChangePassword(RandomNumberGenerator.GetBytes(32), RandomNumberGenerator.GetBytes(16));
        var hash = RandomNumberGenerator.GetBytes(32);
        var salt = RandomNumberGenerator.GetBytes(16);

        var result = user.ChangePassword(hash, salt);

        result.IsSuccess.Should().BeTrue();
        user.PasswordHash.Should().Equal(hash);
        user.PasswordSalt.Should().Equal(salt);
    }

    [Fact]
    public void Deactivate_MovesTheAccountToDeactivated()
    {
        var user = NewMember();

        var result = user.Deactivate();

        result.IsSuccess.Should().BeTrue();
        user.Status.Should().Be(UserLifecycle.Deactivated);
    }

    [Fact]
    public void Deactivate_KeepsTheAccountRow()
    {
        var user = NewMember();

        user.Deactivate();

        user.IsDeleted.Should().BeFalse("deactivation is a status, not a removal, so the account and its history stay readable");
    }

    [Fact]
    public void Roles_AreTheTwoTheModelNames()
    {
        UserRole.Administrator.Name.Should().Be("Administrator");
        UserRole.Member.Name.Should().Be("Member");
        UserLifecycle.Active.Name.Should().Be("Active");
        UserLifecycle.Deactivated.Name.Should().Be("Deactivated");
        UserRole.Administrator.Name.Should().Be(UserRoleName.Administrator, "the token carries the role name, and the permission grants are keyed by the shared constant");
        UserRole.Member.Name.Should().Be(UserRoleName.Member);
    }

    private static User NewMember()
    {
        var created = User.Create(id: null, ValidEmail, ValidName, UserRole.Member);
        created.IsSuccess.Should().BeTrue("a valid member is the starting point of this test");
        return created.Value!;
    }
}
