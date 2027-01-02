using System.Data;
using System.Text.Json.Nodes;
using DietTime.Domain;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;

namespace DietTime.Persistence;

public sealed class AccountDeletionNotAllowedException : Exception;

public interface IDeletedAccountLookup
{
    Task<bool> IsDeletedAsync(Guid userId, CancellationToken ct);
}

public sealed class DeletedAccountLookup(DietTimeDbContext db) : IDeletedAccountLookup
{
    public async Task<bool> IsDeletedAsync(Guid userId, CancellationToken ct) =>
        !await db.Users.AsNoTracking().AnyAsync(u => u.Id == userId, ct);
}

public sealed class AccountDeletionService(DietTimeDbContext db,
    ILogger<AccountDeletionService>? logger = null)
{
    public async Task DeleteAsync(Guid userId, CancellationToken ct)
    {
        await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        try
        {
            await DeleteInTransactionAsync(userId, ct);
            await transaction.CommitAsync(ct);
            logger?.LogInformation("Account deletion committed.");
        }
        catch (Exception error)
        {
            await transaction.RollbackAsync(CancellationToken.None);
            db.ChangeTracker.Clear();
            // Exception messages can contain database values. Log only safe metadata.
            logger?.LogWarning("Account deletion rolled back. FailureType={FailureType}", error.GetType().Name);
            throw;
        }
    }

    private async Task DeleteInTransactionAsync(Guid userId, CancellationToken ct)
    {
        // Serialize simultaneous deletion attempts across API instances.
        await db.Database.ExecuteSqlInterpolatedAsync($"SELECT pg_advisory_xact_lock(hashtextextended({userId.ToString()}, 0))", ct);
        var user = await db.Users.SingleOrDefaultAsync(u => u.Id == userId, ct);
        // Only a validated JWT can reach this operation. A retry for an already
        // removed identity succeeds without requiring a request/receipt table.
        if (user is null) return;
        var customerUser = await db.UserProfiles.SingleOrDefaultAsync(u => u.UserId == userId, ct);
        if (customerUser?.IsCustomer != true)
            throw new AccountDeletionNotAllowedException();
        // A staff identity must never be removed through the customer endpoint.
        if (await (from membership in db.UserRoles join role in db.Roles on membership.RoleId equals role.Id
            where membership.UserId == userId && role.NormalizedName != "CUSTOMER" select membership).AnyAsync(ct))
            throw new AccountDeletionNotAllowedException();
        var profiles = await db.CustomerProfiles.Where(p => p.UserId == userId).ToListAsync(ct);
        var profileIds = profiles.Select(p => p.Id).ToArray();
        var orders = await db.Orders.Where(o => profileIds.Contains(o.CustomerProfileId)).ToListAsync(ct);
        var orderIds = orders.Select(o => o.Id).ToArray();
        var addressIds = await db.CustomerAddresses.Where(a => profileIds.Contains(a.CustomerProfileId))
            .Select(a => a.Id).ToArrayAsync(ct);

        // Remove notification payloads and personal notes. Preserve purchased
        // meals, pause schedules and approval states without cancelling orders.
        await db.OrderNotifications.Where(n => orderIds.Contains(n.OrderId)).ExecuteDeleteAsync(ct);
        await db.StaffNotifications.Where(n => orderIds.Contains(n.OrderId) || n.RecipientUserId == userId).ExecuteDeleteAsync(ct);
        await db.StaffNotificationEvents.Where(n => orderIds.Contains(n.OrderId)).ExecuteDeleteAsync(ct);
        var changes = await db.Set<PackageChangeRequest>().Where(n => orderIds.Contains(n.OrderId)).ToListAsync(ct);
        foreach (var change in changes)
        {
            change.Reason = change.ReviewReason = null;
            if (change.RequestedBy == userId) change.RequestedBy = Guid.Empty;
            if (change.ReviewedBy == userId) change.ReviewedBy = null;
            // Pause payloads contain operational dates/version fields and one
            // free-text Reason. Keep the former so approval history stays valid.
            if (JsonNode.Parse(change.PayloadJson) is JsonObject payload && payload.ContainsKey("Reason"))
            {
                payload["Reason"] = null;
                change.PayloadJson = payload.ToJsonString();
            }
        }
        await db.Set<SubscriptionPause>().Where(n => orderIds.Contains(n.OrderId))
            .ExecuteUpdateAsync(s => s.SetProperty(n => n.Reason, (string?)null)
                .SetProperty(n => n.CreatedBy, n => n.CreatedBy == userId ? Guid.Empty : n.CreatedBy), ct);
        var days = db.Set<SubscriptionServiceDay>().Where(d => d.OrderId.HasValue && orderIds.Contains(d.OrderId.Value));
        var dayIds = await days.Select(d => d.Id).ToArrayAsync(ct);
        await db.Set<CustomerMealSelectionHistory>().Where(s => dayIds.Contains(s.SubscriptionServiceDayId) && s.ChangedBy == userId)
            .ExecuteUpdateAsync(s => s.SetProperty(h => h.ChangedBy, (Guid?)null), ct);
        await db.Set<CustomerMealSelection>().Where(s => dayIds.Contains(s.SubscriptionServiceDayId))
            .ExecuteUpdateAsync(s => s.SetProperty(n => n.CreatedBy, n => n.CreatedBy == userId ? null : n.CreatedBy)
                .SetProperty(n => n.UpdatedBy, n => n.UpdatedBy == userId ? null : n.UpdatedBy), ct);
        await days.ExecuteUpdateAsync(s => s.SetProperty(d => d.ReviewReason, (string?)null)
            .SetProperty(d => d.CreatedBy, d => d.CreatedBy == userId ? null : d.CreatedBy)
            .SetProperty(d => d.UpdatedBy, d => d.UpdatedBy == userId ? null : d.UpdatedBy)
            .SetProperty(d => d.FulfilledBy, d => d.FulfilledBy == userId ? null : d.FulfilledBy), ct);
        await db.OrderStatusHistory.Where(h => orderIds.Contains(h.OrderId)).ExecuteUpdateAsync(s => s
            .SetProperty(h => h.Notes, (string?)null)
            .SetProperty(h => h.ChangedBy, h => h.ChangedBy == userId ? null : h.ChangedBy), ct);
        foreach (var order in orders)
        {
            order.CustomerAddressId = null;
            order.DeliveryAddressName = order.DeliveryBuildingNo = order.DeliveryStreetNo = order.DeliveryUnitNumber = null;
            order.DeliveryZoneNo = order.DeliveryDirections = order.DeliveryFormattedAddress = null;
            order.DeliveryLatitude = order.DeliveryLongitude = null;
            order.DeliveryArea = "";
            order.RejectionReason = order.HoldReason = order.FulfillmentBlockedReason = null;
            if (order.CreatedBy == userId) order.CreatedBy = null;
            if (order.UpdatedBy == userId) order.UpdatedBy = null;
            order.RowVersion++;
        }
        await db.SaveChangesAsync(ct); // Detach address FKs before deleting addresses.
        await db.CustomerAddresses.Where(a => profileIds.Contains(a.CustomerProfileId)).ExecuteDeleteAsync(ct);
        await db.CustomerNutritionTargets.Where(a => profileIds.Contains(a.CustomerProfileId)).ExecuteDeleteAsync(ct);
        await db.CustomerProfilePreferences.Where(a => profileIds.Contains(a.CustomerProfileId)).ExecuteDeleteAsync(ct);
        await db.CustomerProfileAllergens.Where(a => profileIds.Contains(a.CustomerProfileId)).ExecuteDeleteAsync(ct);
        foreach (var profile in profiles)
        {
            // Keep only a non-identifying FK anchor when financial records exist.
            if (!orders.Any(o => o.CustomerProfileId == profile.Id)) { db.Remove(profile); continue; }
            profile.UserId = null;
            profile.PreferredName = profile.GenderCode = profile.BmiCategoryCode = profile.GoalCode = null;
            profile.DateOfBirth = null;
            profile.HeightCm = profile.WeightKg = profile.Bmi = null;
            profile.DailyRoutineCode = profile.ActivityLevelCode = null;
            profile.IsActive = profile.IsAppTourEnabled = profile.AllergensConfirmed = profile.PreferencesConfirmed = false;
            profile.OnboardingStatus = "NOT_STARTED";
            profile.OnboardingCompletedAt = null;
            profile.PreferredLanguage = "en";
            profile.CreatedBy = profile.UpdatedBy = null;
            profile.RowVersion++;
        }
        // A legacy Customer can be linked to multiple identities. It is not an
        // exclusively owned target in that case and must not be anonymised here.
        var ownsCustomer = customerUser.CustomerId is { } customerId
            && !await db.UserProfiles.AnyAsync(p => p.CustomerId == customerId && p.UserId != userId, ct);
        // Order IDs are retained ledger references, not personal profile targets.
        var identifiers = profileIds.Append(userId).Concat(addressIds)
            .Select(id => id.ToString()).ToList();
        if (ownsCustomer) identifiers.Add(customerUser.CustomerId!.Value.ToString());
        var customerLinks = profileIds.ToList();
        if (ownsCustomer && customerUser.CustomerId is { } linkedCustomerId) customerLinks.Add(linkedCustomerId);
        // Keep plan/menu master records; remove only the customer association.
        await db.MealPlanTemplates.Where(p => p.CustomerId.HasValue && customerLinks.Contains(p.CustomerId.Value))
            .ExecuteUpdateAsync(s => s.SetProperty(p => p.CustomerId, (Guid?)null), ct);
        await CleanAuditAsync(userId, identifiers, ct);
        if (user.PhoneNumber is { } phone)
            await db.Set<PhoneOtpChallenge>().Where(c => c.PhoneNumber == phone).ExecuteDeleteAsync(ct);
        await db.RefreshTokens.Where(t => t.UserId == userId).ExecuteDeleteAsync(ct);
        await db.UserAttributes.Where(t => t.UserId == userId).ExecuteDeleteAsync(ct);
        db.UserProfiles.Remove(customerUser);
        if (ownsCustomer && customerUser.CustomerId is { } id)
            await db.Customers.Where(c => c.Id == id).ExecuteDeleteAsync(ct);
        // Save the detached profile before the identity cascade executes.
        await db.SaveChangesAsync(ct);
        db.Users.Remove(user);
        await db.SaveChangesAsync(ct);
    }

    private async Task CleanAuditAsync(Guid userId, List<string> identifiers, CancellationToken ct)
    {
        // Retain financial, security, mutation, shared and unknown events. Only
        // successful personal-profile/address reads by this customer are eligible.
        // Requiring every target to be owned also protects shared system events.
        var eligibleIds = await db.AuditEvents.Where(a => a.ActorUserId == userId
            && (a.Source == "FLUTTER" || a.Source == "API"))
            .Where(a => a.HttpMethod == "GET" && a.StatusCode == 200 && a.Outcome == "SUCCEEDED"
                && ((a.EntityType == "CustomerProfile" && (a.Action == "Get" || a.Action == "GetPersonalInfo"))
                    || (a.EntityType == "CustomerAddresses" && (a.Action == "Get" || a.Action == "GetAll")))
                && !a.Targets.Any(t => !identifiers.Contains(t.TargetId)))
            .Select(a => a.Id).ToArrayAsync(ct);

        // Materialise IDs before deleting targets; re-evaluating an ownership
        // predicate after removing the children could select different parents.
        var deletedTargets = await db.Set<AuditEventTarget>().Where(t => eligibleIds.Contains(t.AuditEventId))
            .ExecuteDeleteAsync(ct);
        var deletedEvents = await db.AuditEvents.Where(a => eligibleIds.Contains(a.Id)).ExecuteDeleteAsync(ct);
        var anonymisedEvents = await db.AuditEvents.Where(a => a.ActorUserId == userId)
            .ExecuteUpdateAsync(s => s.SetProperty(a => a.ActorUserId, (Guid?)null)
                .SetProperty(a => a.ActorName, (string?)null), ct);
        // Remove only this customer's target identifiers. Other targets and the
        // retained event metadata remain intact for security/financial review.
        var anonymisedTargets = await db.Set<AuditEventTarget>().Where(t => identifiers.Contains(t.TargetId))
            .ExecuteUpdateAsync(s => s.SetProperty(t => t.TargetId, t => "[deleted:" + t.Id.ToString() + "]"), ct);
        logger?.LogInformation("Account deletion audit cleanup. DeletedEvents={DeletedEvents} DeletedTargets={DeletedTargets} AnonymisedEvents={AnonymisedEvents} AnonymisedTargets={AnonymisedTargets}",
            deletedEvents, deletedTargets, anonymisedEvents, anonymisedTargets);
    }

}
