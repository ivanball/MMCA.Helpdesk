// template:begin signIn
using System.Security.Claims;
// template:end signIn
using System.Text.Json;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
// template:begin signIn
using Microsoft.AspNetCore.Mvc.Infrastructure;
// template:end signIn
using Microsoft.Extensions.Logging.Abstractions;
using MMCA.Common.Application.Interfaces.Mapping;
using MMCA.Common.Application.UseCases.Contracts;
using MMCA.Common.Application.UseCases.Crud;
using MMCA.Common.Shared.Abstractions;
using MMCA.Helpdesk.Tickets.API.Controllers;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.AddComment;
// template:begin status
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.ChangeStatus;
// template:end status
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.Create;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.Delete;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.EditComment;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.GetById;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.RemoveComment;
using MMCA.Helpdesk.Tickets.Domain.Tickets;
using MMCA.Helpdesk.Tickets.Shared.Tickets;
using Moq;

namespace MMCA.Helpdesk.Architecture.Tests.Tickets;

/// <summary>
/// Whose name a new child of a ticket is stored under. The request is read from JSON text rather than
/// constructed, so the tests say what a caller can achieve with a body, whatever members the request
/// type declares. The controller is built over mocked handlers: no host and no database is involved.
/// </summary>
public sealed class TicketsControllerCommentAuthorTests
{
    private const TicketIdentifierType TicketId = 7;

    private const int NamedInTheBody = 99;

    private const string Text = "Looking into it.";

    private readonly Mock<ICommandHandler<AddCommentCommand, Result<TicketCommentDTO>>> _addChild = new();

    public TicketsControllerCommentAuthorTests() =>
        _addChild
            .Setup(h => h.HandleAsync(It.IsAny<AddCommentCommand>(), It.IsAny<CancellationToken>()))
            .ReturnsAsync((AddCommentCommand command, CancellationToken _) => Result.Success(new TicketCommentDTO
            {
                Id = TicketCommentId.From(1),
                Body = command.Body,
                AuthorUserId = command.AuthorUserId,
            }));

    // template:begin signInSwap
    [Fact]
    public async Task AddCommentAsync_StoresTheSignedInCaller_WhateverTheBodyNames()
    {
        const int callerId = 42;
        var controller = CreateController();
        controller.ControllerContext.HttpContext.User = SignedIn("42");

        await controller.AddCommentAsync(TicketId, RequestNamingAnAuthor(), TestContext.Current.CancellationToken);

        _addChild.Verify(
            h => h.HandleAsync(new AddCommentCommand(TicketId, Text, callerId), It.IsAny<CancellationToken>()),
            Times.Once,
            "the author is the signed-in caller, not the account the body names");
        _addChild.VerifyNoOtherCalls();
    }

    [Theory]
    [InlineData(null)]
    [InlineData("not-a-number")]
    public async Task AddCommentAsync_ACallerWithoutAUsableUserId_Gets401_AndNothingIsStored(string? userId)
    {
        var controller = CreateController();
        controller.ControllerContext.HttpContext.User = SignedIn(userId);

        var response = await controller.AddCommentAsync(TicketId, RequestNamingAnAuthor(), TestContext.Current.CancellationToken);

        response.Result.Should().BeAssignableTo<IStatusCodeActionResult>()
            .Which.StatusCode.Should().Be(StatusCodes.Status401Unauthorized);
        _addChild.VerifyNoOtherCalls();
    }

    private static ClaimsPrincipal SignedIn(string? userId)
    {
        List<Claim> claims = [new("name", "Signed In Person")];
        if (userId is not null)
        {
            claims.Add(new Claim("sub", userId));
        }

        return new ClaimsPrincipal(new ClaimsIdentity(claims, authenticationType: "Test"));
    }

    // template:end signInSwap
    private static AddCommentRequest RequestNamingAnAuthor() =>
        JsonSerializer.Deserialize<AddCommentRequest>(
            $$"""{"body":"{{Text}}","authorUserId":{{NamedInTheBody}}}""",
            JsonSerializerOptions.Web)!;

    private TicketsController CreateController() =>
        new(
            queryService: Mock.Of<IEntityQueryService<Ticket, TicketDTO, TicketIdentifierType>>(),
            getByIdHandler: Mock.Of<IQueryHandler<GetTicketByIdQuery, Result<TicketDTO>>>(),
            createHandler: Mock.Of<ICommandHandler<TicketCreateRequest, Result<TicketDTO>>>(),
            updateHandler: Mock.Of<ICommandHandler<UpdateEntityCommand<Ticket, TicketUpdateRequest, TicketIdentifierType>, Result<TicketDTO>>>(),
            // template:begin status
            changeStatusHandler: Mock.Of<ICommandHandler<ChangeTicketStatusCommand, Result<TicketDTO>>>(),
            // template:end status
            deleteHandler: Mock.Of<ICommandHandler<DeleteTicketCommand, Result>>(),
            addCommentHandler: _addChild.Object,
            editCommentHandler: Mock.Of<ICommandHandler<EditCommentCommand, Result>>(),
            removeCommentHandler: Mock.Of<ICommandHandler<RemoveCommentCommand, Result>>(),
            logger: NullLogger<TicketsController>.Instance)
        {
            ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() },
        };
}
