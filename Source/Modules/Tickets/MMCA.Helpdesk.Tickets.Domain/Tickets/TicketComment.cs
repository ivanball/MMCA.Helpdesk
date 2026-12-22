using MMCA.Common.Domain.Attributes;
using MMCA.Common.Domain.Entities;
using MMCA.Common.Domain.Extensions;
using MMCA.Common.Domain.Interfaces;
using MMCA.Common.Shared.Abstractions;
using MMCA.Helpdesk.Tickets.Shared.Tickets;

namespace MMCA.Helpdesk.Tickets.Domain.Tickets;

/// <summary>
/// A comment on a <see cref="Ticket"/>. Child entity of the Ticket aggregate; created and managed
/// template:begin tenancySwap
/// through the aggregate root, never directly. Marked <see cref="ITenantEntity"/> so the child rows
/// carry the same isolation as the root; <see cref="IAuditedEntity"/> is deliberately NOT applied
/// template:end tenancySwap
/// here, because the audit trail records history per aggregate.
/// </summary>
[IdValueGenerated]
// template:begin tenancySwap
public sealed class TicketComment : AuditableBaseEntity<TicketCommentId>, ITenantEntity
// template:end tenancySwap
{
    [Navigation]
    public Ticket? Ticket { get; private set; }

    // template:begin tenancy
    // Owning tenant, stamped by the framework's tenant interceptor on insert (see Ticket.TenantId).
    public string TenantId { get; private set; } = string.Empty;

    // template:end tenancy
    public TicketIdentifierType TicketId { get; init; }

    public string Body { get; private set; }

    // The user id of the comment author: an Identity account id where the app has sign-in.
    public int AuthorUserId { get; private set; }

    private TicketComment(string body, int authorUserId)
    {
        Body = body;
        AuthorUserId = authorUserId;
    }

    public static Result<TicketComment> Create(
        TicketCommentId? id,
        string body,
        int authorUserId)
    {
        var validation = TicketInvariants.EnsureCommentBodyIsValid(body, nameof(Create));
        if (validation.IsFailure)
        {
            return Result.Failure<TicketComment>(validation.Errors);
        }

        bool isIdValueGenerated = typeof(TicketComment).IsIdValueGenerated;

        var comment = new TicketComment(body, authorUserId)
        {
            Id = isIdValueGenerated ? default : id!.Value,
        };

        return Result.Success(comment);
    }

    public Result EditBody(string body)
    {
        var validation = TicketInvariants.EnsureCommentBodyIsValid(body, nameof(EditBody));
        if (validation.IsFailure)
        {
            return validation;
        }

        Body = body;

        return Result.Success();
    }
}
