using System.Globalization;
using Asp.Versioning;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging;
using MMCA.Common.API.Concurrency;
using MMCA.Common.API.Controllers;
using MMCA.Common.API.Idempotency;
using MMCA.Common.API.Pagination;
using MMCA.Common.Application.Interfaces.Mapping;
using MMCA.Common.Application.UseCases.Contracts;
using MMCA.Common.Application.UseCases.Crud;
using MMCA.Common.Shared.Abstractions;
// template:begin signInChild
using MMCA.Common.Shared.Auth;
// template:end signInChild
// template:begin child
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.AddComment;
// template:end child
// template:begin status
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.ChangeStatus;
// template:end status
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.Create;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.Delete;
// template:begin child
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.EditComment;
// template:end child
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.GetById;
// template:begin child
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.RemoveComment;
// template:end child
using MMCA.Helpdesk.Tickets.Domain.Tickets;
using MMCA.Helpdesk.Tickets.Shared.Tickets;

namespace MMCA.Helpdesk.Tickets.API.Controllers;

/// <summary>
/// REST API for support tickets. Read endpoints (GetAll / paged) come from
/// <see cref="EntityControllerBase{TEntity, TDTO, TId}"/>; the write operations inject their
/// handlers directly. Failures map to RFC 9457 ProblemDetails via <c>HandleFailure</c>.
/// </summary>
[ApiController]
[Route("[controller]")]
[ApiVersion("1.0")]
// template:begin signInSwap
// Every action needs a signed-in caller: the app's Identity module issues the token (or, after an
// extraction, the issuer named by Authentication:JwtBearer:Authority), and the app's query filters
// scope each read and write it makes. Add a policy here to narrow it further.
[Authorize]
// template:end signInSwap
// Opts in to the framework's cursor-paged list read, GET Tickets/cursor (newest first by id), which
// the UI's ticket list pages through with "load more". Without it the inherited action is removed.
[SupportsCursorPaging]
public sealed class TicketsController(
    IEntityQueryService<Ticket, TicketDTO, TicketIdentifierType> queryService,
    IQueryHandler<GetTicketByIdQuery, Result<TicketDTO>> getByIdHandler,
    ICommandHandler<TicketCreateRequest, Result<TicketDTO>> createHandler,
    ICommandHandler<UpdateEntityCommand<Ticket, TicketUpdateRequest, TicketIdentifierType>, Result<TicketDTO>> updateHandler,
    // template:begin status
    ICommandHandler<ChangeTicketStatusCommand, Result<TicketDTO>> changeStatusHandler,
    // template:end status
    ICommandHandler<DeleteTicketCommand, Result> deleteHandler,
    // template:begin child
    ICommandHandler<AddCommentCommand, Result<TicketCommentDTO>> addCommentHandler,
    ICommandHandler<EditCommentCommand, Result> editCommentHandler,
    ICommandHandler<RemoveCommentCommand, Result> removeCommentHandler,
    // template:end child
    ILogger<TicketsController> logger)
    : EntityControllerBase<Ticket, TicketDTO, TicketIdentifierType>(queryService, logger)
{
    // Tickets are the shared queue, not per-user rows: every caller of this controller already lists them all (only the EF query filters scope them), so the export mirrors GET /Tickets.
    protected override bool AllowUnscopedExport => true;

    /// <summary>Gets a single ticket by id, with its children.</summary>
    [HttpGet("{id}/details")]
    [ProducesResponseType(StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    public async Task<ActionResult<TicketDTO>> GetDetailsAsync(
        TicketIdentifierType id,
        CancellationToken cancellationToken)
    {
        var result = await getByIdHandler.HandleAsync(new GetTicketByIdQuery(id), cancellationToken).ConfigureAwait(false);
        return result.IsFailure ? HandleFailure(result.Errors) : Ok(result.Value);
    }

    /// <summary>
    /// Opens a new ticket. <c>[Idempotent]</c> puts the action behind the <c>Idempotency-Key</c>
    /// replay contract, so a client that retries a timed-out POST gets the original response
    /// replayed instead of opening a second ticket. Callers that send no key are unaffected.
    /// </summary>
    [HttpPost]
    [Idempotent]
    [ProducesResponseType(StatusCodes.Status201Created)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    public async Task<ActionResult<TicketDTO>> CreateAsync(
        TicketCreateRequest request,
        CancellationToken cancellationToken)
    {
        var result = await createHandler.HandleAsync(request, cancellationToken).ConfigureAwait(false);
        if (!result.TryGetValue(out var dto))
        {
            return HandleFailure(result.Errors);
        }

        // Build a relative Location URI directly rather than CreatedAtAction(nameof(GetByIdAsync), ...):
        // route-link generation against the versioned base GetById route throws "No route matches the
        // supplied values".
        var locationUri = new Uri(string.Create(CultureInfo.InvariantCulture, $"Tickets/{dto.Id}"), UriKind.Relative);
        return Created(locationUri, dto);
    }

    /// <summary>
    /// Updates a ticket's editable details. <c>[SupportsIfMatch]</c> makes the write conditional:
    /// the caller states the concurrency token as an <c>If-Match</c> header (the <c>ETag</c> the
    /// read returned), a missing header answers 428 before the action runs, and a stale token
    /// answers 412 (ADR-035). The body never carries the token.
    /// <para>
    /// The command is the framework's generic <c>UpdateEntityCommand</c>, constructed here rather
    /// than mapped: it carries the request whole, so the action names no ticket field. The framework
    /// helper states the decoded token on the command, dispatches it, and answers 200 with the
    /// refreshed ticket and its <c>ETag</c>, so a client can chain its next conditional write without
    /// a second read. <c>[SupportsIfMatch]</c> documents the 412 and 428 answers itself.
    /// <c>[Idempotent]</c> answers a repeat of the same request with the first answer: without it, a
    /// retry after a lost answer would meet the version its own first try moved, and be refused.
    /// </para>
    /// </summary>
    [HttpPut("{id}")]
    [Idempotent]
    [SupportsIfMatch]
    [ProducesResponseType(StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    public Task<ActionResult<TicketDTO>> UpdateAsync(
        TicketIdentifierType id,
        TicketUpdateRequest request,
        CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(request);

        return HandleConditionalCommandWithResponseAsync(
            updateHandler,
            token => new UpdateEntityCommand<Ticket, TicketUpdateRequest, TicketIdentifierType>(id, request, token),
            cancellationToken: cancellationToken);
    }

    // template:begin status
    /// <summary>
    /// Changes a ticket's status. A conditional write through <c>If-Match</c>, same contract as the
    /// details update (ADR-035), answered with the refreshed ticket and its <c>ETag</c>.
    /// </summary>
    [HttpPut("{id}/status")]
    [Idempotent]
    [SupportsIfMatch]
    [ProducesResponseType(StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    public Task<ActionResult<TicketDTO>> ChangeStatusAsync(
        TicketIdentifierType id,
        ChangeTicketStatusRequest request,
        CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(request);

        return HandleConditionalCommandWithResponseAsync(
            changeStatusHandler,
            token => new ChangeTicketStatusCommand(id, request.Status) { RowVersion = token },
            cancellationToken: cancellationToken);
    }

    // template:end status
    /// <summary>Soft-deletes a ticket, cascading to its children.</summary>
    [HttpDelete("{id}")]
    [ProducesResponseType(StatusCodes.Status204NoContent)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    public async Task<IActionResult> DeleteAsync(
        TicketIdentifierType id,
        CancellationToken cancellationToken)
    {
        var result = await deleteHandler.HandleAsync(new DeleteTicketCommand(id), cancellationToken).ConfigureAwait(false);
        return result.IsFailure ? HandleFailure(result.Errors) : NoContent();
    }

    // template:begin child
    /// <summary>
    /// Adds a comment to a ticket. <c>[Idempotent]</c> for the same reason the create action is: a
    /// retried POST must not append the same comment twice.
    /// template:begin signIn
    /// The author is the signed-in caller, never a value the request names; a caller whose token
    /// carries no user id gets 401.
    /// template:end signIn
    /// </summary>
    [HttpPost("{id}/comments")]
    [Idempotent]
    [ProducesResponseType(StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    public async Task<ActionResult<TicketCommentDTO>> AddCommentAsync(
        TicketIdentifierType id,
        AddCommentRequest request,
        CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(request);

        // template:begin signInSwapAlso
        if (User.GetUserId() is not { } authorUserId)
        {
            return Unauthorized();
        }

        var result = await addCommentHandler.HandleAsync(
            new AddCommentCommand(id, request.Body, authorUserId),
            cancellationToken).ConfigureAwait(false);
        // template:end signInSwapAlso
        if (result.IsFailure)
        {
            return HandleFailure(result.Errors);
        }

        return Ok(result.Value);
    }

    /// <summary>
    /// Edits the body of an existing comment. A conditional write through <c>If-Match</c>, stating
    /// the owning ticket's token (ADR-035).
    /// </summary>
    [HttpPut("{id}/comments/{commentId}")]
    [Idempotent]
    [SupportsIfMatch]
    [ProducesResponseType(StatusCodes.Status204NoContent)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    public async Task<IActionResult> EditCommentAsync(
        TicketIdentifierType id,
        TicketCommentId commentId,
        EditCommentRequest request,
        CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(request);

        return await HandleConditionalCommandAsync(
            editCommentHandler,
            token => new EditCommentCommand(id, commentId, request.Body) { RowVersion = token },
            cancellationToken: cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Removes (soft-deletes) a comment from a ticket.</summary>
    [HttpDelete("{id}/comments/{commentId}")]
    [ProducesResponseType(StatusCodes.Status204NoContent)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    public async Task<IActionResult> RemoveCommentAsync(
        TicketIdentifierType id,
        TicketCommentId commentId,
        CancellationToken cancellationToken)
    {
        var result = await removeCommentHandler.HandleAsync(
            new RemoveCommentCommand(id, commentId),
            cancellationToken).ConfigureAwait(false);
        return result.IsFailure ? HandleFailure(result.Errors) : NoContent();
    }
    // template:end child
}
