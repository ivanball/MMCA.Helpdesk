using MMCA.Common.Domain.Attributes;
using MMCA.Common.Domain.Entities;
using MMCA.Common.Domain.Enums;
using MMCA.Common.Domain.Extensions;
using MMCA.Common.Domain.Interfaces;
using MMCA.Common.Shared.Abstractions;
using MMCA.Helpdesk.Tickets.Domain.Tickets.DomainEvents;
// template:begin child
using MMCA.Helpdesk.Tickets.Shared.Tickets;

// template:end child
namespace MMCA.Helpdesk.Tickets.Domain.Tickets;

/// <summary>
/// Support-ticket aggregate root. Created through the <see cref="Create"/> factory (returns a
/// <see cref="Result{T}"/>), mutated through guarded methods that raise <see cref="TicketChanged"/>
/// domain events.
/// template:begin child
/// Comments are growable children managed via <see cref="AddComment"/>.
/// template:end child
/// template:begin tenancySwap
/// Marked <see cref="IAuditedEntity"/> (field-level change history) and <see cref="ITenantEntity"/>
/// (per-tenant row isolation). The first is inert until the host calls <c>AddAuditTrail</c>. The
/// second is not: its column and query filter are always in the model, and until a tenant is resolved
/// (<c>AddMultiTenancy</c>) a read finds no rows and a save is refused.
/// template:end tenancySwap
/// </summary>
[IdValueGenerated]
// template:begin tenancySwap
public sealed class Ticket : AuditableAggregateRootEntity<TicketIdentifierType>, IAuditedEntity, ITenantEntity
// template:end tenancySwap
{
    public string Title { get; private set; }
    // template:begin tenancy

    // Owning tenant. Written by the framework's tenant interceptor on insert from the tenant resolved
    // for the request (claim, then X-Tenant-Id header); domain code never assigns it.
    public string TenantId { get; private set; } = string.Empty;
    // template:end tenancy
    // template:begin description
    public string Description { get; private set; }
    // template:end description
    // template:begin status
    public TicketLifecycle Status { get; private set; }
    // template:end status

    // template:begin owner
    // The user id of the requester: an Identity account id where the app has sign-in.
    public int RequesterUserId { get; private set; }

    // template:end owner
    // template:begin child
    private readonly List<TicketComment> _comments = [];

    [Navigation(IsCollection = true)]
    public IReadOnlyCollection<TicketComment> Comments => _comments.AsReadOnly();

    // template:end child
    private Ticket(string title, string description, int requesterUserId)
    {
        Title = title;
        // template:begin description
        Description = description;
        // template:end description
        // template:begin owner
        RequesterUserId = requesterUserId;
        // template:end owner
        // template:begin status
        Status = TicketLifecycle.Open;
        // template:end status
    }

    public static Result<Ticket> Create(TicketIdentifierType? id, string title, string description, int requesterUserId)
    {
        var validation = Result.Combine(TicketInvariants.EnsureTitleIsValid(title, nameof(Create)), TicketInvariants.EnsureDescriptionIsValid(description, nameof(Create)));
        if (validation.IsFailure)
        {
            return Result.Failure<Ticket>(validation.Errors);
        }

        bool isIdValueGenerated = typeof(Ticket).IsIdValueGenerated;

        var ticket = new Ticket(title, description, requesterUserId)
        {
            Id = isIdValueGenerated ? default : id!.Value,
        };

        // No "Added" domain event here: the Id is database-generated (still 0 at this point), so an
        // event captured now would carry a meaningless id. Creation is signalled by the
        // TicketOpenedIntegrationEvent that CreateTicketHandler publishes after the save, with the
        // real id, in the same transaction; it is dispatched once that transaction commits.
        return Result.Success(ticket);
    }

    // template:begin child
    public Result<TicketComment> AddComment(
        TicketCommentId? id,
        string body,
        int authorUserId)
    {
        // template:begin status
        var validation = TicketInvariants.EnsureStatusAllowsComments(Status, nameof(AddComment));
        if (validation.IsFailure)
        {
            return Result.Failure<TicketComment>(validation.Errors);
        }

        // template:end status
        var commentResult = TicketComment.Create(id, body, authorUserId);
        if (!commentResult.TryGetValue(out var comment))
        {
            return Result.Failure<TicketComment>(commentResult.Errors);
        }

        _comments.Add(comment);
        AddDomainEvent(new TicketChanged(DomainEntityState.Updated, Id));

        return Result.Success(comment);
    }

    // template:end child
    public Result UpdateDetails(string title, string description)
    {
        var validation = Result.Combine(TicketInvariants.EnsureTitleIsValid(title, nameof(UpdateDetails)), TicketInvariants.EnsureDescriptionIsValid(description, nameof(UpdateDetails)));
        if (validation.IsFailure)
        {
            return validation;
        }

        Title = title;
        // template:begin description
        Description = description;
        // template:end description
        AddDomainEvent(new TicketChanged(DomainEntityState.Updated, Id));

        return Result.Success();
    }

    // template:begin child
    public Result EditComment(TicketCommentId commentId, string body)
    {
        // template:begin status
        var statusValidation = TicketInvariants.EnsureStatusAllowsComments(Status, nameof(EditComment));
        if (statusValidation.IsFailure)
        {
            return statusValidation;
        }

        // template:end status
        var commentResult = GetChildOrNotFound(_comments, commentId, nameof(EditComment));
        if (!commentResult.TryGetValue(out var comment))
        {
            return Result.Failure(commentResult.Errors);
        }

        var editResult = comment.EditBody(body);
        if (editResult.IsFailure)
        {
            return editResult;
        }

        AddDomainEvent(new TicketChanged(DomainEntityState.Updated, Id));

        return Result.Success();
    }

    public Result RemoveComment(TicketCommentId commentId)
    {
        // template:begin status
        var statusValidation = TicketInvariants.EnsureStatusAllowsComments(Status, nameof(RemoveComment));
        if (statusValidation.IsFailure)
        {
            return statusValidation;
        }

        // template:end status
        // The framework helper is the lookup plus the child's own Delete(), with the same NotFound
        // failure the lookup alone would have produced. The removed comment comes back in the result
        // rather than being consumed there, because which domain event a removal raises is aggregate
        // vocabulary: the helper owns the mechanics, this method owns the meaning.
        var commentResult = RemoveChildOrNotFound(_comments, commentId, nameof(RemoveComment));
        if (commentResult.IsFailure)
        {
            return Result.Failure(commentResult.Errors);
        }

        AddDomainEvent(new TicketChanged(DomainEntityState.Updated, Id));

        return Result.Success();
    }

    // template:end child
    // template:begin status
    public Result ChangeStatus(TicketLifecycle newStatus)
    {
        ArgumentNullException.ThrowIfNull(newStatus);

        if (Status.Equals(newStatus))
        {
            return Result.Success();
        }

        Status = newStatus;
        // template:begin notificationsExampleSwap
        // The one change that carries the status, the requester and the title, so a handler can tell
        // the requester from the event alone (NotifyRequesterOfStatusChangeHandler).
        AddDomainEvent(new TicketChanged(DomainEntityState.Updated, Id, newStatus.Name, RequesterUserId, Title));

        // template:end notificationsExampleSwap
        return Result.Success();
    }

    // template:end status
    public override Result Delete()
    {
        var result = base.Delete();
        if (result.IsFailure)
        {
            return result;
        }

        // template:begin child
        foreach (var comment in _comments.Where(c => !c.IsDeleted))
        {
            comment.Delete();
        }

        // template:end child
        AddDomainEvent(new TicketChanged(DomainEntityState.Deleted, Id));

        return result;
    }
}
