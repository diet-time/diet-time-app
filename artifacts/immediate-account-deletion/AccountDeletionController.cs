using System.Security.Claims;
using Asp.Versioning;
using DietTime.Contracts;
using DietTime.Persistence;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace DietTime.Meal.Api.Controllers;

public sealed record ConfirmAccountDeletion(bool ConfirmDeletion);

[ApiController]
[ApiVersionNeutral]
[Authorize(AuthenticationSchemes = JwtBearerDefaults.AuthenticationScheme)]
[Route("api/customers/me")]
public sealed class AccountDeletionController(AccountDeletionService deletion) : ControllerBase
{
    [HttpDelete]
    public async Task<IActionResult> Delete(ConfirmAccountDeletion confirmation, CancellationToken ct)
    {
        if (!Guid.TryParse(User.FindFirstValue(ClaimTypes.NameIdentifier), out var userId)) return Unauthorized();
        if (!confirmation.ConfirmDeletion)
            return BadRequest(new ApiResponse<object> { Errors = [new("confirmation_required", "Explicit deletion confirmation is required.")] });
        try
        {
            await deletion.DeleteAsync(userId, ct);
            return Ok(ApiResponse<object>.Ok(new { status = "completed" }));
        }
        catch (UnauthorizedAccessException) { return Unauthorized(); }
        catch (AccountDeletionNotAllowedException)
        {
            return StatusCode(403, new ApiResponse<object> { Errors = [new("customer_account_required", "Only customer accounts can be deleted here.")] });
        }
        catch (PostgresException ex) when (ex.SqlState is PostgresErrorCodes.SerializationFailure or PostgresErrorCodes.DeadlockDetected)
        {
            return Conflict(new ApiResponse<object> { Errors = [new("deletion_retry", "Your account changed during deletion. Please retry.")] });
        }
        catch (Exception ex) when (ex is DbUpdateException or PostgresException)
        {
            return StatusCode(500, new ApiResponse<object> { Errors = [new("deletion_failed", "Unable to delete your account. Please try again.")] });
        }
    }
}
