using MMCA.Common.Shared.DTOs;

namespace MMCA.Helpdesk.Tickets.Shared.Tickets;

/// <summary>
/// Read model for a <c>TicketComment</c> child entity.
/// </summary>
public record class TicketCommentDTO : IBaseDTO<TicketCommentId>
{
    /// <summary>
    /// The longest body a child entry accepts. Declared on the wire contract so the UI caps its input
    /// boxes at the value the domain invariant, the validators and the column enforce.
    /// </summary>
    public const int BodyMaxLength = 4000;

    public required TicketCommentId Id { get; init; }
    public required string Body { get; init; }
    public required int AuthorUserId { get; init; }
}
