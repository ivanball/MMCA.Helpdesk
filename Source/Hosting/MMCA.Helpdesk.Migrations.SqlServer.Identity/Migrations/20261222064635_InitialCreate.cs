using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace MMCA.Helpdesk.Migrations.SqlServer.Identity.Migrations
{
    /// <inheritdoc />
    public partial class InitialCreate : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.EnsureSchema(
                name: "dbo");

            migrationBuilder.EnsureSchema(
                name: "Identity");

            migrationBuilder.CreateTable(
                name: "AuditTrailEntries",
                schema: "dbo",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    EntityType = table.Column<string>(type: "varchar(256)", unicode: false, maxLength: 256, nullable: false),
                    EntityKey = table.Column<string>(type: "nvarchar(128)", maxLength: 128, nullable: false),
                    PropertyName = table.Column<string>(type: "varchar(128)", unicode: false, maxLength: 128, nullable: true),
                    OldValue = table.Column<string>(type: "nvarchar(max)", nullable: true),
                    NewValue = table.Column<string>(type: "nvarchar(max)", nullable: true),
                    Operation = table.Column<string>(type: "varchar(16)", unicode: false, maxLength: 16, nullable: false),
                    ChangedBy = table.Column<int>(type: "int", nullable: true),
                    ChangedOn = table.Column<DateTime>(type: "datetime2", nullable: false),
                    CorrelationId = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: true),
                    TenantId = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_AuditTrailEntries", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "InboxMessages",
                schema: "dbo",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    MessageId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    EventType = table.Column<string>(type: "varchar(500)", unicode: false, maxLength: 500, nullable: false),
                    Consumer = table.Column<string>(type: "varchar(256)", unicode: false, maxLength: 256, nullable: false, defaultValue: ""),
                    ProcessedOn = table.Column<DateTime>(type: "datetime2", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_InboxMessages", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "InternalCommands",
                schema: "dbo",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    CommandType = table.Column<string>(type: "varchar(500)", unicode: false, maxLength: 500, nullable: false),
                    Payload = table.Column<string>(type: "nvarchar(max)", nullable: false),
                    ScheduledOn = table.Column<DateTime>(type: "datetime2", nullable: false),
                    CreatedOn = table.Column<DateTime>(type: "datetime2", nullable: false),
                    ProcessedOn = table.Column<DateTime>(type: "datetime2", nullable: true),
                    Attempts = table.Column<int>(type: "int", nullable: false),
                    LastError = table.Column<string>(type: "nvarchar(4000)", maxLength: 4000, nullable: true),
                    DeadLetteredOn = table.Column<DateTime>(type: "datetime2", nullable: true),
                    ClaimedBy = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    ClaimedUntil = table.Column<DateTime>(type: "datetime2", nullable: true),
                    CorrelationId = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: true),
                    TraceId = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: true),
                    SpanId = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: true),
                    TraceFlags = table.Column<byte>(type: "tinyint", nullable: true),
                    UserId = table.Column<int>(type: "int", nullable: true),
                    UserRoles = table.Column<string>(type: "varchar(512)", unicode: false, maxLength: 512, nullable: true),
                    UserPermissions = table.Column<string>(type: "nvarchar(max)", nullable: true),
                    TenantId = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_InternalCommands", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "OutboxMessages",
                schema: "dbo",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    EventType = table.Column<string>(type: "varchar(500)", unicode: false, maxLength: 500, nullable: false),
                    Payload = table.Column<string>(type: "nvarchar(max)", nullable: false),
                    OccurredOn = table.Column<DateTime>(type: "datetime2", nullable: false),
                    ProcessedOn = table.Column<DateTime>(type: "datetime2", nullable: true),
                    RetryCount = table.Column<int>(type: "int", nullable: false),
                    LockedUntil = table.Column<DateTime>(type: "datetime2", nullable: true),
                    LockToken = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    LastError = table.Column<string>(type: "nvarchar(4000)", maxLength: 4000, nullable: true),
                    DeadLetteredOn = table.Column<DateTime>(type: "datetime2", nullable: true),
                    DeadLetterReason = table.Column<string>(type: "varchar(256)", unicode: false, maxLength: 256, nullable: true),
                    TraceId = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: true),
                    SpanId = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: true),
                    TraceFlags = table.Column<byte>(type: "tinyint", nullable: true),
                    OrderingKey = table.Column<string>(type: "varchar(200)", unicode: false, maxLength: 200, nullable: true),
                    TenantId = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: true),
                    UserId = table.Column<int>(type: "int", nullable: true),
                    UserRoles = table.Column<string>(type: "varchar(512)", unicode: false, maxLength: 512, nullable: true),
                    UserPermissions = table.Column<string>(type: "nvarchar(max)", nullable: true),
                    CorrelationId = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_OutboxMessages", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "RefreshSessions",
                schema: "dbo",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    UserId = table.Column<int>(type: "int", nullable: false),
                    TokenHash = table.Column<string>(type: "char(64)", unicode: false, fixedLength: true, maxLength: 64, nullable: false),
                    CreatedAt = table.Column<DateTime>(type: "datetime2", nullable: false),
                    ExpiresAt = table.Column<DateTime>(type: "datetime2", nullable: false),
                    RevokedAt = table.Column<DateTime>(type: "datetime2", nullable: true),
                    ReplacedByTokenHash = table.Column<string>(type: "char(64)", unicode: false, fixedLength: true, maxLength: 64, nullable: true),
                    ReasonRevoked = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: true),
                    SignInId = table.Column<Guid>(type: "uniqueidentifier", nullable: true),
                    IpAddress = table.Column<string>(type: "varchar(45)", unicode: false, maxLength: 45, nullable: true),
                    UserAgent = table.Column<string>(type: "nvarchar(512)", maxLength: 512, nullable: true),
                    DeviceId = table.Column<string>(type: "varchar(256)", unicode: false, maxLength: 256, nullable: true),
                    DeviceName = table.Column<string>(type: "nvarchar(256)", maxLength: 256, nullable: true),
                    DeviceModel = table.Column<string>(type: "nvarchar(256)", maxLength: 256, nullable: true),
                    DeviceManufacturer = table.Column<string>(type: "nvarchar(256)", maxLength: 256, nullable: true),
                    DevicePlatform = table.Column<string>(type: "varchar(256)", unicode: false, maxLength: 256, nullable: true),
                    DeviceFormFactor = table.Column<string>(type: "varchar(256)", unicode: false, maxLength: 256, nullable: true),
                    DeviceType = table.Column<string>(type: "varchar(256)", unicode: false, maxLength: 256, nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_RefreshSessions", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "User",
                schema: "Identity",
                columns: table => new
                {
                    Id = table.Column<int>(type: "int", nullable: false)
                        .Annotation("SqlServer:Identity", "1, 1"),
                    Email = table.Column<string>(type: "nvarchar(254)", maxLength: 254, nullable: false),
                    Name = table.Column<string>(type: "nvarchar(200)", maxLength: 200, nullable: false),
                    Role = table.Column<string>(type: "nvarchar(32)", maxLength: 32, nullable: false),
                    Status = table.Column<string>(type: "nvarchar(32)", maxLength: 32, nullable: false),
                    TenantId = table.Column<string>(type: "varchar(64)", unicode: false, maxLength: 64, nullable: false),
                    PasswordHash = table.Column<byte[]>(type: "varbinary(max)", nullable: false),
                    PasswordSalt = table.Column<byte[]>(type: "varbinary(max)", nullable: false),
                    IsDeleted = table.Column<bool>(type: "bit", nullable: false),
                    CreatedOn = table.Column<DateTime>(type: "datetime2", nullable: false),
                    CreatedBy = table.Column<int>(type: "int", nullable: false),
                    LastModifiedOn = table.Column<DateTime>(type: "datetime2", nullable: true),
                    LastModifiedBy = table.Column<int>(type: "int", nullable: true),
                    DeletedOn = table.Column<DateTime>(type: "datetime2", nullable: true),
                    DeletedBy = table.Column<int>(type: "int", nullable: true),
                    RowVersion = table.Column<byte[]>(type: "rowversion", rowVersion: true, nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_User", x => x.Id);
                });

            migrationBuilder.CreateIndex(
                name: "IX_AuditTrailEntries_ChangedOn",
                schema: "dbo",
                table: "AuditTrailEntries",
                column: "ChangedOn");

            migrationBuilder.CreateIndex(
                name: "IX_AuditTrailEntries_Entity",
                schema: "dbo",
                table: "AuditTrailEntries",
                columns: new[] { "EntityType", "EntityKey", "ChangedOn" });

            migrationBuilder.CreateIndex(
                name: "IX_InboxMessages_MessageId_Consumer",
                schema: "dbo",
                table: "InboxMessages",
                columns: new[] { "MessageId", "Consumer" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_InboxMessages_ProcessedOn",
                schema: "dbo",
                table: "InboxMessages",
                column: "ProcessedOn");

            migrationBuilder.CreateIndex(
                name: "IX_InternalCommands_DeadLettered",
                schema: "dbo",
                table: "InternalCommands",
                column: "DeadLetteredOn",
                filter: "[DeadLetteredOn] IS NOT NULL");

            migrationBuilder.CreateIndex(
                name: "IX_InternalCommands_Pending",
                schema: "dbo",
                table: "InternalCommands",
                column: "ScheduledOn",
                filter: "[ProcessedOn] IS NULL AND [DeadLetteredOn] IS NULL")
                .Annotation("SqlServer:Include", new[] { "Attempts", "ClaimedUntil" });

            migrationBuilder.CreateIndex(
                name: "IX_InternalCommands_Processed",
                schema: "dbo",
                table: "InternalCommands",
                column: "ProcessedOn",
                filter: "[ProcessedOn] IS NOT NULL");

            migrationBuilder.CreateIndex(
                name: "IX_OutboxMessages_Ordering",
                schema: "dbo",
                table: "OutboxMessages",
                columns: new[] { "OrderingKey", "OccurredOn" },
                filter: "[OrderingKey] IS NOT NULL AND [ProcessedOn] IS NULL")
                .Annotation("SqlServer:Include", new[] { "DeadLetteredOn" });

            migrationBuilder.CreateIndex(
                name: "IX_OutboxMessages_Pending",
                schema: "dbo",
                table: "OutboxMessages",
                columns: new[] { "ProcessedOn", "OccurredOn" },
                filter: "[ProcessedOn] IS NULL")
                .Annotation("SqlServer:Include", new[] { "DeadLetteredOn", "LockedUntil" });

            migrationBuilder.CreateIndex(
                name: "IX_OutboxMessages_Processed",
                schema: "dbo",
                table: "OutboxMessages",
                column: "ProcessedOn",
                filter: "[ProcessedOn] IS NOT NULL");

            migrationBuilder.CreateIndex(
                name: "IX_RefreshSessions_ExpiresAt",
                schema: "dbo",
                table: "RefreshSessions",
                column: "ExpiresAt");

            migrationBuilder.CreateIndex(
                name: "IX_RefreshSessions_RevokedAt",
                schema: "dbo",
                table: "RefreshSessions",
                column: "RevokedAt");

            migrationBuilder.CreateIndex(
                name: "IX_RefreshSessions_TokenHash",
                schema: "dbo",
                table: "RefreshSessions",
                column: "TokenHash",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_RefreshSessions_UserId",
                schema: "dbo",
                table: "RefreshSessions",
                columns: new[] { "UserId", "RevokedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_RefreshSessions_UserId_SignInId",
                schema: "dbo",
                table: "RefreshSessions",
                columns: new[] { "UserId", "SignInId", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_User_Email_TenantId",
                schema: "Identity",
                table: "User",
                columns: new[] { "Email", "TenantId" },
                unique: true,
                filter: "[IsDeleted] = 0");

            migrationBuilder.CreateIndex(
                name: "IX_User_TenantId_IsDeleted",
                schema: "Identity",
                table: "User",
                columns: new[] { "TenantId", "IsDeleted" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "AuditTrailEntries",
                schema: "dbo");

            migrationBuilder.DropTable(
                name: "InboxMessages",
                schema: "dbo");

            migrationBuilder.DropTable(
                name: "InternalCommands",
                schema: "dbo");

            migrationBuilder.DropTable(
                name: "OutboxMessages",
                schema: "dbo");

            migrationBuilder.DropTable(
                name: "RefreshSessions",
                schema: "dbo");

            migrationBuilder.DropTable(
                name: "User",
                schema: "Identity");
        }
    }
}
