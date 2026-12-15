using AwesomeAssertions;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.Application.Interfaces.Infrastructure.Persistence;
using MMCA.Common.Application.UseCases.Contracts;
using MMCA.Common.Shared.Abstractions;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.AddComment;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.Create;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.EditComment;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.RemoveComment;
using MMCA.Helpdesk.Tickets.Domain.Tickets;
using MMCA.Helpdesk.Tickets.Shared.Tickets;
using Moq;

namespace MMCA.Helpdesk.Tickets.Application.Tests.Children;

/// <summary>
/// The three child use cases (<see cref="AddCommentHandler"/>, <see cref="EditCommentHandler"/>,
/// <see cref="RemoveCommentHandler"/>) end to end through the aggregate: each loads the ticket
/// tracked and with its children, lets the aggregate decide, and saves only when it agreed.
/// <para>
/// The repository double answers with the ticket only when the load names the child navigation, so a
/// handler that stopped eager-loading it fails here rather than reporting a wrong <c>NotFound</c> in
/// production. Handlers are resolved from the module's own registration, as the host resolves them.
/// </para>
/// </summary>
public sealed class CommentHandlerTests
{
    private const TicketIdentifierType TicketId = 7;

    private const int AuthorUserId = 9;

    private static readonly TicketCommentId UnknownCommentId = new(999);

    private readonly Mock<IUnitOfWork> _unitOfWork = new();

    [Fact]
    public async Task Add_AppendsTheComment_SavesOnce_AndAnswersItsDto()
    {
        var ticket = await NewTicketAsync();
        var handler = ResolveHandler<ICommandHandler<AddCommentCommand, Result<TicketCommentDTO>>>(ticket);
        handler.Should().BeOfType<AddCommentHandler>();

        var result = await handler.HandleAsync(
            new AddCommentCommand(TicketId, "Looking into it.", AuthorUserId),
            TestContext.Current.CancellationToken);

        result.IsSuccess.Should().BeTrue();
        result.Value!.Body.Should().Be("Looking into it.");
        result.Value.AuthorUserId.Should().Be(AuthorUserId);
        ticket.Comments.Should().ContainSingle().Which.Body.Should().Be("Looking into it.");
        VerifySaves(Times.Once());
    }

    [Fact]
    public async Task Add_WithAnInvalidBody_FailsWithoutSaving()
    {
        var ticket = await NewTicketAsync();
        var handler = ResolveHandler<ICommandHandler<AddCommentCommand, Result<TicketCommentDTO>>>(ticket);

        var result = await handler.HandleAsync(
            new AddCommentCommand(TicketId, string.Empty, AuthorUserId),
            TestContext.Current.CancellationToken);

        result.IsFailure.Should().BeTrue("the aggregate keeps the rule even when no validator ran first");
        ticket.Comments.Should().BeEmpty();
        VerifySaves(Times.Never());
    }

    [Fact]
    public async Task Edit_ReplacesTheBody_AndSavesOnce()
    {
        var ticket = await NewTicketAsync();
        var comment = AddComment(ticket);
        var handler = ResolveHandler<ICommandHandler<EditCommentCommand, Result>>(ticket);
        handler.Should().BeOfType<EditCommentHandler>();

        var result = await handler.HandleAsync(
            new EditCommentCommand(TicketId, comment.Id, "Fixed in the next build.") { RowVersion = [1, 2, 3, 4] },
            TestContext.Current.CancellationToken);

        result.IsSuccess.Should().BeTrue();
        comment.Body.Should().Be("Fixed in the next build.");
        VerifySaves(Times.Once());
    }

    [Fact]
    public async Task Edit_OfAnUnknownComment_IsNotFound_WithoutSaving()
    {
        var ticket = await NewTicketAsync();
        var comment = AddComment(ticket);
        var handler = ResolveHandler<ICommandHandler<EditCommentCommand, Result>>(ticket);

        var result = await handler.HandleAsync(
            new EditCommentCommand(TicketId, UnknownCommentId, "Fixed in the next build.") { RowVersion = [1, 2, 3, 4] },
            TestContext.Current.CancellationToken);

        result.Errors.Should().ContainSingle().Which.Type.Should().Be(ErrorType.NotFound);
        comment.Body.Should().Be("Looking into it.");
        VerifySaves(Times.Never());
    }

    [Fact]
    public async Task Remove_SoftDeletesTheComment_AndSavesOnce()
    {
        var ticket = await NewTicketAsync();
        var comment = AddComment(ticket);
        var handler = ResolveHandler<ICommandHandler<RemoveCommentCommand, Result>>(ticket);
        handler.Should().BeOfType<RemoveCommentHandler>();

        var result = await handler.HandleAsync(
            new RemoveCommentCommand(TicketId, comment.Id),
            TestContext.Current.CancellationToken);

        result.IsSuccess.Should().BeTrue();
        comment.IsDeleted.Should().BeTrue("a removal is a soft delete");
        VerifySaves(Times.Once());
    }

    [Fact]
    public async Task Remove_OfAnUnknownComment_IsNotFound_WithoutSaving()
    {
        var ticket = await NewTicketAsync();
        var comment = AddComment(ticket);
        var handler = ResolveHandler<ICommandHandler<RemoveCommentCommand, Result>>(ticket);

        var result = await handler.HandleAsync(
            new RemoveCommentCommand(TicketId, UnknownCommentId),
            TestContext.Current.CancellationToken);

        result.Errors.Should().ContainSingle().Which.Type.Should().Be(ErrorType.NotFound);
        comment.IsDeleted.Should().BeFalse();
        VerifySaves(Times.Never());
    }

    [Fact]
    public async Task EveryCommentCommand_OnAMissingTicket_IsNotFound_WithoutSaving()
    {
        var cancellationToken = TestContext.Current.CancellationToken;

        var added = await ResolveHandler<ICommandHandler<AddCommentCommand, Result<TicketCommentDTO>>>(ticket: null)
            .HandleAsync(new AddCommentCommand(TicketId, "Looking into it.", AuthorUserId), cancellationToken);
        var edited = await ResolveHandler<ICommandHandler<EditCommentCommand, Result>>(ticket: null)
            .HandleAsync(
                new EditCommentCommand(TicketId, UnknownCommentId, "Fixed in the next build.") { RowVersion = [1, 2, 3, 4] },
                cancellationToken);
        var removed = await ResolveHandler<ICommandHandler<RemoveCommentCommand, Result>>(ticket: null)
            .HandleAsync(new RemoveCommentCommand(TicketId, UnknownCommentId), cancellationToken);

        added.Errors.Should().ContainSingle().Which.Type.Should().Be(ErrorType.NotFound);
        edited.Errors.Should().ContainSingle().Which.Type.Should().Be(ErrorType.NotFound);
        removed.Errors.Should().ContainSingle().Which.Type.Should().Be(ErrorType.NotFound);
        VerifySaves(Times.Never());
    }

    // template:begin status
    [Fact]
    public async Task EveryCommentCommand_OnAClosedTicket_IsRefused_WithoutSaving()
    {
        var cancellationToken = TestContext.Current.CancellationToken;
        var ticket = await NewTicketAsync();
        var comment = AddComment(ticket);
        ticket.ChangeStatus(TicketLifecycle.Closed).IsSuccess.Should().BeTrue();

        var added = await ResolveHandler<ICommandHandler<AddCommentCommand, Result<TicketCommentDTO>>>(ticket)
            .HandleAsync(new AddCommentCommand(TicketId, "One more thing.", AuthorUserId), cancellationToken);
        var edited = await ResolveHandler<ICommandHandler<EditCommentCommand, Result>>(ticket)
            .HandleAsync(
                new EditCommentCommand(TicketId, comment.Id, "Fixed in the next build.") { RowVersion = [1, 2, 3, 4] },
                cancellationToken);
        var removed = await ResolveHandler<ICommandHandler<RemoveCommentCommand, Result>>(ticket)
            .HandleAsync(new RemoveCommentCommand(TicketId, comment.Id), cancellationToken);

        added.Errors.Should().ContainSingle().Which.Code.Should().Be("Ticket.Closed");
        edited.Errors.Should().ContainSingle().Which.Code.Should().Be("Ticket.Closed");
        removed.Errors.Should().ContainSingle().Which.Code.Should().Be("Ticket.Closed");
        ticket.Comments.Should().ContainSingle().Which.Body.Should().Be("Looking into it.");
        comment.IsDeleted.Should().BeFalse();
        VerifySaves(Times.Never());
    }

    // template:end status
    private static TicketComment AddComment(Ticket ticket) =>
        ticket.AddComment(id: null, "Looking into it.", AuthorUserId).Value!;

    /// <summary>
    /// Builds the ticket through the module's own create mapper rather than the domain factory, so
    /// the shape flags reach a single object initializer instead of a positional argument list.
    /// </summary>
    /// <returns>A new ticket with no children.</returns>
    private static async Task<Ticket> NewTicketAsync()
    {
        var created = await new TicketCreateRequestMapper().CreateEntityAsync(
            new TicketCreateRequest
            {
                Title = "Cannot log in",
                // template:begin description
                Description = "The login page returns a 500.",
                // template:end description
                // template:begin owner
                RequesterUserId = 42,
                // template:end owner
            },
            TestContext.Current.CancellationToken);

        return created.Value!;
    }

    private void VerifySaves(Times times) =>
        _unitOfWork.Verify(u => u.SaveChangesAsync(It.IsAny<CancellationToken>()), times);

    private THandler ResolveHandler<THandler>(Ticket? ticket)
        where THandler : notnull
    {
        var repository = new Mock<IRepository<Ticket, TicketIdentifierType>>();
        repository
            .Setup(r => r.GetByIdAsync(
                TicketId,
                It.Is<IEnumerable<string>>(includes => includes.Contains(nameof(Ticket.Comments))),
                true,
                It.IsAny<CancellationToken>()))
            .ReturnsAsync(ticket);

        _unitOfWork.Setup(u => u.GetRepository<Ticket, TicketIdentifierType>()).Returns(repository.Object);
        _unitOfWork.Setup(u => u.SaveChangesAsync(It.IsAny<CancellationToken>())).ReturnsAsync(1);

        var services = new ServiceCollection();
        services.AddSingleton(_unitOfWork.Object);
        services.AddModuleTicketsApplication();

        // Disposing the provider is safe here: the resolved handler already holds its dependencies.
        using var provider = services.BuildServiceProvider();
        return provider.GetRequiredService<THandler>();
    }
}
