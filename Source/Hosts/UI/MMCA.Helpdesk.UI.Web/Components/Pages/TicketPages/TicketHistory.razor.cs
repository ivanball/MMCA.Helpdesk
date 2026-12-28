using System.Globalization;
using Microsoft.AspNetCore.Components;
using Microsoft.Extensions.Localization;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.Auditing;
using MMCA.Common.UI.Services.Auditing;

namespace MMCA.Helpdesk.UI.Web.Components.Pages.TicketPages;

/// <summary>
/// The change history of one ticket, a read-only report: the framework's <c>AuditHistoryPanel</c>
/// over <see cref="IAuditHistoryUIService"/>, reading the application's one audit-history endpoint
/// (<c>GET Admin/AuditHistory/Ticket/{id}</c>, the module's <c>AuditHistoryController</c>) oldest
/// first, so the ticket's story reads from the change that created it down to the latest.
/// </summary>
public partial class TicketHistory
{
    // The endpoint's route and the name it knows the aggregate by: the controller's [Route] and the
    // aggregate's simple type name, which the endpoint matches in any case.
    private const string RoutePrefix = "Admin/AuditHistory";
    private const string EntityAlias = "Ticket";

    private const int PageSize = 20;

    /// <summary>Gets or sets the ticket whose history is shown.</summary>
    [Parameter] public int Id { get; set; }

    [Inject] private IAuditHistoryUIService AuditHistory { get; set; } = default!;

    [Inject] private IStringLocalizer<TicketHistory> L { get; set; } = default!;

    private string DetailUrl => string.Create(CultureInfo.InvariantCulture, $"/tickets/{Id}");

    // The panel's page fetcher. The endpoint orders before it pages, so page 1 holds the EARLIEST
    // changes and every further page continues forward in time.
    private Task<Result<IReadOnlyList<AuditHistoryEntryDTO>>> FetchPageAsync(int page, int pageSize, CancellationToken cancellationToken) =>
        AuditHistory.GetPageAsync(
            RoutePrefix,
            EntityAlias,
            Id.ToString(CultureInfo.InvariantCulture),
            page,
            pageSize,
            AuditHistoryOrder.OldestFirst,
            cancellationToken);
}
