namespace MMCA.Helpdesk.Tickets.Shared.Tickets;

/// <summary>
/// Request body for appending a comment to a ticket (the ticket id comes from the route).
/// template:begin signInSwap
/// It names no author: the API takes the signed-in caller.
/// </summary>
/// <param name="Body">The comment text.</param>
public sealed record AddCommentRequest(
    // template:end signInSwap
    string Body);
