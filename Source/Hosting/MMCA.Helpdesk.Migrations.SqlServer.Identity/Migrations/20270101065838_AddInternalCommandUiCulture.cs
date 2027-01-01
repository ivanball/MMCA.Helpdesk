using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace MMCA.Helpdesk.Migrations.SqlServer.Identity.Migrations
{
    /// <inheritdoc />
    public partial class AddInternalCommandUiCulture : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "UiCulture",
                schema: "dbo",
                table: "InternalCommands",
                type: "varchar(85)",
                unicode: false,
                maxLength: 85,
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "UiCulture",
                schema: "dbo",
                table: "InternalCommands");
        }
    }
}
