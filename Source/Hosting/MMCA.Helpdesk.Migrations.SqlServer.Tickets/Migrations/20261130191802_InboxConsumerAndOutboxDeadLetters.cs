using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace MMCA.Helpdesk.Migrations.SqlServer.Tickets.Migrations
{
    /// <inheritdoc />
    public partial class InboxConsumerAndOutboxDeadLetters : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropIndex(
                name: "IX_OutboxMessages_Ordering",
                schema: "dbo",
                table: "OutboxMessages");

            migrationBuilder.DropIndex(
                name: "IX_OutboxMessages_Pending",
                schema: "dbo",
                table: "OutboxMessages");

            migrationBuilder.DropIndex(
                name: "IX_InboxMessages_MessageId",
                schema: "dbo",
                table: "InboxMessages");

            migrationBuilder.AddColumn<string>(
                name: "DeadLetterReason",
                schema: "dbo",
                table: "OutboxMessages",
                type: "varchar(256)",
                unicode: false,
                maxLength: 256,
                nullable: true);

            migrationBuilder.AddColumn<DateTime>(
                name: "DeadLetteredOn",
                schema: "dbo",
                table: "OutboxMessages",
                type: "datetime2",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "Consumer",
                schema: "dbo",
                table: "InboxMessages",
                type: "varchar(256)",
                unicode: false,
                maxLength: 256,
                nullable: false,
                defaultValue: "");

            // Dead-letter backfill (MMCA.Common UPGRADING): rows the old rule treated as dead letters
            // (RetryCount >= Outbox:MaxRetries, which this host leaves at the default 5) become explicit
            // dead letters, so the claim does not pick them up again and the dead-letter listing shows them.
            migrationBuilder.Sql(
                """
                UPDATE [dbo].[OutboxMessages]
                SET [DeadLetteredOn] = COALESCE([LockedUntil], [OccurredOn]),
                    [DeadLetterReason] = 'retries_exhausted'
                WHERE [ProcessedOn] IS NULL AND [RetryCount] >= 5;
                """);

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
                name: "IX_InboxMessages_MessageId_Consumer",
                schema: "dbo",
                table: "InboxMessages",
                columns: new[] { "MessageId", "Consumer" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropIndex(
                name: "IX_OutboxMessages_Ordering",
                schema: "dbo",
                table: "OutboxMessages");

            migrationBuilder.DropIndex(
                name: "IX_OutboxMessages_Pending",
                schema: "dbo",
                table: "OutboxMessages");

            migrationBuilder.DropIndex(
                name: "IX_InboxMessages_MessageId_Consumer",
                schema: "dbo",
                table: "InboxMessages");

            migrationBuilder.DropColumn(
                name: "DeadLetterReason",
                schema: "dbo",
                table: "OutboxMessages");

            migrationBuilder.DropColumn(
                name: "DeadLetteredOn",
                schema: "dbo",
                table: "OutboxMessages");

            migrationBuilder.DropColumn(
                name: "Consumer",
                schema: "dbo",
                table: "InboxMessages");

            migrationBuilder.CreateIndex(
                name: "IX_OutboxMessages_Ordering",
                schema: "dbo",
                table: "OutboxMessages",
                columns: new[] { "OrderingKey", "OccurredOn" },
                filter: "[OrderingKey] IS NOT NULL AND [ProcessedOn] IS NULL")
                .Annotation("SqlServer:Include", new[] { "RetryCount" });

            migrationBuilder.CreateIndex(
                name: "IX_OutboxMessages_Pending",
                schema: "dbo",
                table: "OutboxMessages",
                columns: new[] { "ProcessedOn", "OccurredOn" },
                filter: "[ProcessedOn] IS NULL")
                .Annotation("SqlServer:Include", new[] { "RetryCount", "LockedUntil" });

            migrationBuilder.CreateIndex(
                name: "IX_InboxMessages_MessageId",
                schema: "dbo",
                table: "InboxMessages",
                column: "MessageId",
                unique: true);
        }
    }
}
