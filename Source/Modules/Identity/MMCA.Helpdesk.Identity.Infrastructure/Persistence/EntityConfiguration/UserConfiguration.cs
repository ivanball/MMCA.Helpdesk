using Microsoft.EntityFrameworkCore.Metadata.Builders;
using MMCA.Common.Infrastructure.Persistence.Configuration.EntityTypeConfiguration;
using MMCA.Common.Infrastructure.Persistence.Conversions;
using MMCA.Helpdesk.Identity.Domain.Users;

namespace MMCA.Helpdesk.Identity.Infrastructure.Persistence.EntityConfiguration;

/// <summary>
/// EF Core configuration for the <see cref="User"/> aggregate. <c>base.Configure</c> wires the Id,
/// template:begin tenancySwap
/// soft-delete flag + query filter, audit fields, and concurrency token from the framework base; the
/// tenant column, its index and its query filter follow from <c>ITenantEntity</c>.
/// template:end tenancySwap
/// </summary>
internal sealed class UserConfiguration : EntityTypeConfigurationSQLServer<User, UserIdentifierType>
{
    /// <summary>The width of the role and status columns, which hold the member names.</summary>
    internal const int NameColumnMaxLength = 32;

    public override void Configure(EntityTypeBuilder<User> builder)
    {
        base.Configure(builder);

        builder.Property(p => p.Email)
            .HasConversion(new EmailValueConverter())
            .HasMaxLength(UserInvariants.EmailMaxLength)
            .IsRequired();

        // template:begin tenancySwap
        // One live account per address WITHIN a tenant: each tenant has its own accounts, so the same
        // address may sign up in two. The framework's soft-delete convention filters a unique index to
        // live rows, so a removed account frees its address.
        builder.HasIndex(p => new { p.Email, p.TenantId })
            .IsUnique();

        // template:end tenancySwap
        builder.Property(p => p.Name)
            .HasMaxLength(UserInvariants.NameMaxLength)
            .IsRequired();

        // Stored as the member names, so a renumbered member never changes a row.
        builder.Property(p => p.Role)
            .HasConversion(new EnumerationNameValueConverter<UserRole>())
            .HasMaxLength(NameColumnMaxLength)
            .IsRequired();

        builder.Property(p => p.Status)
            .HasConversion(new EnumerationNameValueConverter<UserLifecycle>())
            .HasMaxLength(NameColumnMaxLength)
            .IsRequired();

        // Internal on the entity, so mapped by name rather than found by convention.
        builder.Property(p => p.PasswordHash)
            .IsRequired();

        builder.Property(p => p.PasswordSalt)
            .IsRequired();
    }
}
