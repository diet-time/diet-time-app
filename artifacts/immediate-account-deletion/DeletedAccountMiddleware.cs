using System.Security.Claims;
using DietTime.Persistence;
using Microsoft.AspNetCore.Authorization;

namespace DietTime.Meal.Api.Middleware;

// Runs after authorization so forbidden endpoints preserve their existing
// responses without requiring a customer database lookup.
public sealed class DeletedAccountMiddleware(RequestDelegate next)
{
    public async Task InvokeAsync(HttpContext context, IDeletedAccountLookup accounts)
    {
        var endpoint = context.GetEndpoint();
        if (context.User.Identity?.IsAuthenticated != true || endpoint?.Metadata.GetMetadata<IAllowAnonymous>() is not null
            || endpoint?.Metadata.GetOrderedMetadata<IAuthorizeData>().Count == 0)
        { await next(context); return; }
        var request = context.Request;
        var deletion = HttpMethods.IsDelete(request.Method) && request.Path == "/api/customers/me";
        if (!deletion && Guid.TryParse(context.User.FindFirstValue(ClaimTypes.NameIdentifier), out var userId)
            && await accounts.IsDeletedAsync(userId, context.RequestAborted))
        {
            context.Response.StatusCode = StatusCodes.Status401Unauthorized;
            await context.Response.WriteAsJsonAsync(new { code = "account_deleted", message = "This account has been deleted." });
            return;
        }
        await next(context);
    }
}
