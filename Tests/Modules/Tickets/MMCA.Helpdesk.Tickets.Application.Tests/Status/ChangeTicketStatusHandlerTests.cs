using AwesomeAssertions;
using Microsoft.Extensions.DependencyInjection;
using MMCA.Common.Application.Interfaces.Infrastructure.Persistence;
using MMCA.Common.Application.UseCases.Contracts;
using MMCA.Common.Shared.Abstractions;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.ChangeStatus;
using MMCA.Helpdesk.Tickets.Application.Tickets.UseCases.Create;
using MMCA.Helpdesk.Tickets.Domain.Tickets;
using MMCA.Helpdesk.Tickets.Shared.Tickets;
using Moq;

namespace MMCA.Helpdesk.Tickets.Application.Tests.Status;

/// <summary>
/// What <see cref="ChangeTicketStatusHandler"/> saves and what it refuses. The conversion between the
/// wire enum and the aggregate's lifecycle is pinned by <see cref="TicketStatusContractTests"/>.
/// </summary>
public sealed class ChangeTicketStatusHandlerTests
{
    private const TicketIdentifierType TicketId = 7;

    private readonly Mock<IUnitOfWork> _unitOfWork = new();

    [Fact]
    public async Task ChangeStatus_AppliesTheStatus_AndSavesOnce()
    {
        var ticket = await NewTicketAsync();

        var result = await ChangeStatusAsync(ticket, TicketStatus.InProgress);

        result.IsSuccess.Should().BeTrue();
        ticket.Status.Should().Be(TicketLifecycle.InProgress);
        VerifySaves(Times.Once());
    }

    [Fact]
    public async Task ChangeStatus_MovesAClosedTicketBackToOpen()
    {
        var ticket = await NewTicketAsync();
        ticket.ChangeStatus(TicketLifecycle.Closed).IsSuccess.Should().BeTrue();

        var result = await ChangeStatusAsync(ticket, TicketStatus.Open);

        result.IsSuccess.Should().BeTrue("a closed ticket takes no other activity, but its status can still be changed");
        ticket.Status.Should().Be(TicketLifecycle.Open);
        VerifySaves(Times.Once());
    }

    [Fact]
    public async Task ChangeStatus_ToAValueNoMemberCarries_FailsWithoutSaving()
    {
        var ticket = await NewTicketAsync();

        var result = await ChangeStatusAsync(ticket, (TicketStatus)99);

        result.IsFailure.Should().BeTrue();
        ticket.Status.Should().Be(TicketLifecycle.Open);
        VerifySaves(Times.Never());
    }

    [Fact]
    public async Task ChangeStatus_OfAMissingTicket_IsNotFound_WithoutSaving()
    {
        var result = await ChangeStatusAsync(ticket: null, TicketStatus.Closed);

        result.Errors.Should().ContainSingle().Which.Type.Should().Be(ErrorType.NotFound);
        VerifySaves(Times.Never());
    }

    /// <summary>
    /// Builds the ticket through the module's own create mapper rather than the domain factory, so
    /// the shape flags reach a single object initializer instead of a positional argument list.
    /// </summary>
    /// <returns>A new, open ticket.</returns>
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

    private async Task<Result<TicketDTO>> ChangeStatusAsync(Ticket? ticket, TicketStatus status)
    {
        var repository = new Mock<IRepository<Ticket, TicketIdentifierType>>();
        repository
            .Setup(r => r.GetByIdAsync(
                TicketId,
                It.IsAny<IEnumerable<string>>(),
                true,
                It.IsAny<CancellationToken>()))
            .ReturnsAsync(ticket);

        _unitOfWork.Setup(u => u.GetRepository<Ticket, TicketIdentifierType>()).Returns(repository.Object);
        _unitOfWork.Setup(u => u.SaveChangesAsync(It.IsAny<CancellationToken>())).ReturnsAsync(1);

        var services = new ServiceCollection();
        services.AddSingleton(_unitOfWork.Object);
        services.AddModuleTicketsApplication();

        await using var provider = services.BuildServiceProvider();
        var handler = provider.GetRequiredService<ICommandHandler<ChangeTicketStatusCommand, Result<TicketDTO>>>();
        handler.Should().BeOfType<ChangeTicketStatusHandler>();

        return await handler.HandleAsync(
            new ChangeTicketStatusCommand(TicketId, status) { RowVersion = [1, 2, 3, 4] },
            TestContext.Current.CancellationToken);
    }
}
