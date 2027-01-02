using System.IdentityModel.Tokens.Jwt;
using System.Net;
using System.Net.Http.Json;
using System.Security.Claims;
using System.Text;
using DietTime.Domain;
using DietTime.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Hosting;
using Microsoft.IdentityModel.Tokens;
using Npgsql;

namespace DietTime.Meal.Api.IntegrationTests;

public sealed class AccountDeletionTests : IAsyncLifetime
{
    private readonly string? adminConnection = Environment.GetEnvironmentVariable("UPCOMING_MEALS_TEST_CONNECTION");
    private readonly string database = "diettime_deletion_" + Guid.NewGuid().ToString("N");
    private string connection = "";
    private ApiFactory factory = null!;
    private HttpClient client = null!;
    private Guid userId, profileId;

    public async Task InitializeAsync()
    {
        if (adminConnection is null) return;
        await using var admin = new NpgsqlConnection(adminConnection);
        await admin.OpenAsync();
        await new NpgsqlCommand($"CREATE DATABASE {database}", admin).ExecuteNonQueryAsync();
        connection = new NpgsqlConnectionStringBuilder(adminConnection) { Database = database }.ConnectionString;
        factory = new ApiFactory(connection, services => services.RemoveAll<IHostedService>());
        client = factory.CreateClient();
        await using var db = Context();
        await db.Database.EnsureCreatedAsync();
        // These FKs exist in database/scripts/pg_dump.sql but are not all
        // represented in the EF model used by EnsureCreated.
        await db.Database.ExecuteSqlRawAsync("""
            ALTER TABLE public.orders ADD CONSTRAINT fk_orders_customer_profile
                FOREIGN KEY (customer_profile_id) REFERENCES public.customer_profiles(id);
            ALTER TABLE public.orders ADD CONSTRAINT fk_orders_customer_address
                FOREIGN KEY (customer_address_id) REFERENCES public.customer_addresses(id);
            ALTER TABLE public.customer_meal_selection_history ADD CONSTRAINT fk_customer_meal_selection_history_selection
                FOREIGN KEY (customer_meal_selection_id) REFERENCES public.customer_meal_selections(id);
            ALTER TABLE public.customer_meal_selection_history ADD CONSTRAINT fk_customer_meal_selection_history_service_day
                FOREIGN KEY (subscription_service_day_id) REFERENCES public.subscription_service_days(id);
            """);
        userId = Guid.NewGuid(); profileId = Guid.NewGuid();
        db.Users.Add(new ApplicationUser { Id = userId, UserName = "+97455555555", NormalizedUserName = "+97455555555", PhoneNumber = "+97455555555", Email = "delete@example.test" });
        var customer = new Customer { Id = Guid.NewGuid(), CustomerName = "Private customer", Mobile = "+97455555555", Email = "delete@example.test", Weight = 70 };
        db.Customers.Add(customer);
        db.UserProfiles.Add(new UserProfile { UserId = userId, CustomerId = customer.Id, IsCustomer = true, FirstName = "Delete", Mobile = "+97455555555" });
        db.CustomerProfiles.Add(new CustomerProfile { Id = profileId, UserId = userId, PreferredName = "Private name", HeightCm = 175, WeightKg = 70, Bmi = 23 });
        db.CustomerAddresses.Add(new CustomerAddress { Id = Guid.NewGuid(), CustomerProfileId = profileId, Area = "Private area", Directions = "Private directions" });
        db.CustomerNutritionTargets.Add(new CustomerNutritionTarget { Id = Guid.NewGuid(), CustomerProfileId = profileId, DailyCaloriesKcal = 1800 });
        db.CustomerProfilePreferences.Add(new CustomerProfilePreference { Id = Guid.NewGuid(), CustomerProfileId = profileId, PreferenceCode = "PRIVATE" });
        db.RefreshTokens.Add(new RefreshToken { UserId = userId,
            TokenHash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(Encoding.UTF8.GetBytes("old-refresh-token"))),
            ExpiresAt = DateTimeOffset.UtcNow.AddDays(1) });
        db.Set<PhoneOtpChallenge>().Add(new PhoneOtpChallenge { PhoneNumber = "+97455555555" });
        await db.SaveChangesAsync();
        Authenticate();
    }

    public async Task DisposeAsync()
    {
        if (adminConnection is null) return;
        client.Dispose(); await factory.DisposeAsync();
        NpgsqlConnection.ClearAllPools();
        await using var admin = new NpgsqlConnection(adminConnection);
        await admin.OpenAsync();
        await new NpgsqlCommand($"DROP DATABASE {database} WITH (FORCE)", admin).ExecuteNonQueryAsync();
    }

    private DietTimeDbContext Context() => new(new DbContextOptionsBuilder<DietTimeDbContext>()
        .UseNpgsql(connection).UseSnakeCaseNamingConvention().Options);

    private void Authenticate() => client.DefaultRequestHeaders.Authorization = new("Bearer",
        new JwtSecurityTokenHandler().WriteToken(new JwtSecurityToken("DietTime.Tests", "DietTime.Tests",
            [new Claim(ClaimTypes.NameIdentifier, userId.ToString())], expires: DateTime.UtcNow.AddMinutes(10),
            signingCredentials: new SigningCredentials(new SymmetricSecurityKey(Encoding.UTF8.GetBytes("test-only-key-at-least-thirty-two-characters-long")), SecurityAlgorithms.HmacSha256))));

    private Task<HttpResponseMessage> Delete(bool confirm = true) => client.SendAsync(new HttpRequestMessage(HttpMethod.Delete, "/api/customers/me")
        { Content = JsonContent.Create(new { confirmDeletion = confirm }) });

    private async Task AddOrders(string status, int count = 1, string payment = PaymentStatuses.Paid)
    {
        await using var db = Context();
        var plan = new MealPlanTemplate { Id = Guid.NewGuid(), Code = Guid.NewGuid().ToString(), VersionGroupId = Guid.NewGuid() };
        var price = new MealPlanPrice { Id = Guid.NewGuid(), Plan = plan };
        db.AddRange(plan, price);
        for (var i = 0; i < count; i++)
            db.Orders.Add(new Order { Id = Guid.NewGuid(), CustomerProfileId = profileId, MealPlanTemplateId = plan.Id, MealPlanPriceId = price.Id,
                OrderNumber = "DELETE-" + Guid.NewGuid().ToString("N")[..12], IdempotencyKey = Guid.NewGuid().ToString(),
                Status = status, PaymentStatus = payment, TotalAmount = 100, DeliveryArea = "Private area", DeliveryDirections = "Private notes",
                EndDate = new DateOnly(2027, 2, 1) });
        await db.SaveChangesAsync();
    }

    [UpcomingPostgresFact]
    public async Task No_orders_deletes_personal_data_revokes_sessions_and_retries_are_idempotent()
    {
        Assert.Equal(HttpStatusCode.NotFound, (await client.GetAsync("/api/customers/me/deletion")).StatusCode);
        var response = await Delete();
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var result = await response.Content.ReadFromJsonAsync<System.Text.Json.JsonElement>();
        Assert.Empty(result.GetProperty("errors").EnumerateArray());
        Assert.Equal("completed", result.GetProperty("data").GetProperty("status").GetString());
        Assert.Equal(HttpStatusCode.OK, (await Delete()).StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, (await client.GetAsync("/api/customers/profile")).StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, (await client.PostAsJsonAsync("/api/v1/auth/refresh", new { refreshToken = "old-refresh-token" })).StatusCode);
        await using var db = Context();
        Assert.False(await db.Users.AnyAsync(u => u.Id == userId));
        Assert.False(await db.CustomerProfiles.AnyAsync(p => p.Id == profileId));
        Assert.Empty(await db.CustomerAddresses.ToListAsync());
        Assert.Empty(await db.CustomerNutritionTargets.ToListAsync());
        Assert.Empty(await db.CustomerProfilePreferences.ToListAsync());
        Assert.Empty(await db.UserProfiles.ToListAsync());
        Assert.Empty(await db.Customers.ToListAsync());
        Assert.Empty(await db.RefreshTokens.ToListAsync());
        Assert.Empty(await db.Set<PhoneOtpChallenge>().ToListAsync());
        Assert.False(db.Model.GetEntityTypes().Any(e => e.GetTableName() == "account_deletion_requests"));
    }

    [UpcomingPostgresFact]
    public async Task Completed_orders_keep_financial_ledger_without_profile_or_address_identifiers()
    {
        await AddOrders(OrderStatuses.Completed);
        var staffId = Guid.NewGuid();
        await using (var setup = Context())
        {
            var completedOrder = await setup.Orders.SingleAsync();
            completedOrder.CreatedBy = staffId;
            completedOrder.UpdatedBy = userId;
            completedOrder.CustomerAddressId = (await setup.CustomerAddresses.SingleAsync()).Id;
            var day = new SubscriptionServiceDay { Id = Guid.NewGuid(), OrderId = completedOrder.Id, SubscriptionId = completedOrder.Id,
                ServiceDate = new DateOnly(2027, 1, 1), ReviewReason = "Private note", CreatedBy = userId, UpdatedBy = staffId, FulfilledBy = userId };
            var selection = new CustomerMealSelection { Id = Guid.NewGuid(), SubscriptionServiceDayId = day.Id, MenuItemId = Guid.NewGuid() };
            var history = new OrderStatusHistory { Id = Guid.NewGuid(), OrderId = completedOrder.Id, Status = OrderStatuses.Completed,
                Notes = "Private note", ChangedBy = userId };
            setup.AddRange(day, selection, history);
            await setup.SaveChangesAsync();
            setup.AddRange(new CustomerMealSelectionHistory { CustomerMealSelectionId = selection.Id, SubscriptionServiceDayId = day.Id,
                    NewMenuItemId = selection.MenuItemId, ChangedBy = userId },
                new PackageChangeRequest { OrderId = completedOrder.Id, RequestedBy = userId, Status = "APPROVED", Reason = "Private note",
                    PayloadJson = """{"PauseStartDate":"2027-01-01","Reason":"Private note"}""" },
                new SubscriptionPause { OrderId = completedOrder.Id, SubscriptionId = completedOrder.Id, CreatedBy = userId, Reason = "Private note" },
                new OrderNotification { OrderId = completedOrder.Id, HistoryId = history.Id, RecipientPhone = "+97455555555" },
                new StaffNotificationEvent { OrderId = completedOrder.Id, EventType = "ORDER_APPROVED", DeduplicationKey = "test" },
                new StaffNotification { OrderId = completedOrder.Id, RecipientUserId = userId, EventType = "ORDER_APPROVED", DeduplicationKey = "test", Message = "Private note" },
                new UserAttribute { UserId = userId, Key = "PRIVATE", Value = "Private value" });
            await setup.SaveChangesAsync();
        }
        Assert.Equal(HttpStatusCode.OK, (await Delete()).StatusCode);
        await using var db = Context();
        var order = await db.Orders.SingleAsync();
        Assert.Equal(100, order.TotalAmount);
        Assert.Equal(staffId, order.CreatedBy); Assert.Null(order.UpdatedBy);
        Assert.Equal("", order.DeliveryArea); Assert.Null(order.DeliveryDirections);
        var profile = await db.CustomerProfiles.SingleAsync();
        Assert.Null(profile.UserId); Assert.Null(profile.PreferredName); Assert.Null(profile.WeightKg); Assert.Null(profile.Bmi);
        Assert.False(profile.IsActive); Assert.Empty(await db.CustomerAddresses.ToListAsync());
        Assert.Single(await db.MealPlanTemplates.ToListAsync());
        Assert.Null(order.CustomerAddressId);
        Assert.Null((await db.Set<CustomerMealSelectionHistory>().SingleAsync()).ChangedBy);
        Assert.Single(await db.Set<CustomerMealSelection>().ToListAsync());
        var change = await db.Set<PackageChangeRequest>().SingleAsync();
        Assert.Equal("APPROVED", change.Status); Assert.Null(change.Reason); Assert.Equal(Guid.Empty, change.RequestedBy);
        using var payload = System.Text.Json.JsonDocument.Parse(change.PayloadJson);
        Assert.Equal("2027-01-01", payload.RootElement.GetProperty("PauseStartDate").GetString());
        Assert.Equal(System.Text.Json.JsonValueKind.Null, payload.RootElement.GetProperty("Reason").ValueKind);
        var pause = await db.Set<SubscriptionPause>().SingleAsync();
        Assert.Equal("CONFIRMED", pause.Status); Assert.Null(pause.Reason); Assert.Equal(Guid.Empty, pause.CreatedBy);
        Assert.Empty(await db.OrderNotifications.ToListAsync());
        Assert.Empty(await db.StaffNotifications.ToListAsync());
        Assert.Empty(await db.StaffNotificationEvents.ToListAsync());
        Assert.Empty(await db.UserAttributes.ToListAsync());
        Assert.Null((await db.Set<SubscriptionServiceDay>().SingleAsync()).ReviewReason);
        Assert.Null((await db.Set<SubscriptionServiceDay>().SingleAsync()).FulfilledBy);
        Assert.Equal(staffId, (await db.Set<SubscriptionServiceDay>().SingleAsync()).UpdatedBy);
        Assert.Null((await db.OrderStatusHistory.SingleAsync()).Notes);
        Assert.Null((await db.OrderStatusHistory.SingleAsync()).ChangedBy);
    }

    [UpcomingPostgresFact]
    public async Task Confirmation_and_real_bearer_identity_are_required()
    {
        Assert.Equal(HttpStatusCode.BadRequest, (await Delete(false)).StatusCode);
        client.DefaultRequestHeaders.Authorization = null;
        Assert.Equal(HttpStatusCode.Unauthorized, (await Delete()).StatusCode);
        client.DefaultRequestHeaders.Add("X-Development-User-Id", userId.ToString());
        Assert.Equal(HttpStatusCode.Unauthorized, (await Delete()).StatusCode);
        await using var db = Context(); Assert.True(await db.Users.AnyAsync(u => u.Id == userId));
    }

    [UpcomingPostgresFact]
    public async Task Staff_accounts_cannot_be_deleted_from_the_customer_endpoint()
    {
        await using (var db = Context())
        {
            var roleId = Guid.NewGuid();
            db.Roles.Add(new Microsoft.AspNetCore.Identity.IdentityRole<Guid> { Id = roleId, Name = "Admin", NormalizedName = "ADMIN" });
            db.UserRoles.Add(new Microsoft.AspNetCore.Identity.IdentityUserRole<Guid> { UserId = userId, RoleId = roleId });
            await db.SaveChangesAsync();
        }
        Assert.Equal(HttpStatusCode.Forbidden, (await Delete()).StatusCode);
        await using var verify = Context();
        Assert.True(await verify.Users.AnyAsync(u => u.Id == userId));
        Assert.Equal("Private name", (await verify.CustomerProfiles.SingleAsync()).PreferredName);
    }

    [UpcomingPostgresFact]
    public async Task Pending_orders_and_multiple_active_subscriptions_do_not_delay_deletion_or_change_order_states()
    {
        await AddOrders(OrderStatuses.PendingApproval);
        await AddOrders(OrderStatuses.Active, 2);
        Guid serviceDayId, selectionId;
        await using (var setup = Context())
        {
            var active = await setup.Orders.FirstAsync(o => o.Status == OrderStatuses.Active);
            serviceDayId = Guid.NewGuid(); selectionId = Guid.NewGuid();
            setup.Add(new SubscriptionServiceDay { Id = serviceDayId, OrderId = active.Id, SubscriptionId = active.Id,
                ServiceDate = new DateOnly(2027, 2, 1), Status = "PLANNED" });
            setup.Add(new CustomerMealSelection { Id = selectionId, SubscriptionServiceDayId = serviceDayId, MenuItemId = Guid.NewGuid() });
            setup.Add(new SubscriptionPause { OrderId = active.Id, SubscriptionId = active.Id, CreatedBy = userId,
                PauseStartDate = new DateOnly(2027, 1, 5), ResumeDate = new DateOnly(2027, 1, 8), Reason = "Private note" });
            await setup.SaveChangesAsync();
        }
        var response = await Delete();
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var data = (await response.Content.ReadFromJsonAsync<System.Text.Json.JsonElement>()).GetProperty("data");
        Assert.Equal("completed", data.GetProperty("status").GetString());
        await using var db = Context();
        Assert.False(await db.Users.AnyAsync(u => u.Id == userId));
        Assert.Equal(2, await db.Orders.CountAsync(o => o.Status == OrderStatuses.Active));
        Assert.Equal(1, await db.Orders.CountAsync(o => o.Status == OrderStatuses.PendingApproval));
        Assert.Equal("PLANNED", (await db.Set<SubscriptionServiceDay>().SingleAsync(d => d.Id == serviceDayId)).Status);
        Assert.Equal(selectionId, (await db.Set<CustomerMealSelection>().SingleAsync()).Id);
        var pause = await db.Set<SubscriptionPause>().SingleAsync();
        Assert.Equal("CONFIRMED", pause.Status);
        Assert.Equal(new DateOnly(2027, 1, 8), pause.ResumeDate);
        Assert.All(await db.Orders.ToListAsync(), order => {
            Assert.Equal(PaymentStatuses.Paid, order.PaymentStatus);
            Assert.Equal(100, order.TotalAmount);
            Assert.Equal(new DateOnly(2027, 2, 1), order.EndDate);
            Assert.Equal("", order.DeliveryArea);
        });
    }

    [UpcomingPostgresFact]
    public async Task Outstanding_payment_does_not_delay_deletion_or_issue_a_refund()
    {
        await AddOrders(OrderStatuses.Completed, payment: PaymentStatuses.Unpaid);
        Assert.Equal(HttpStatusCode.OK, (await Delete()).StatusCode);
        await using var db = Context();
        Assert.Equal(PaymentStatuses.Unpaid, (await db.Orders.SingleAsync()).PaymentStatus);
        Assert.False(await db.Users.AnyAsync(u => u.Id == userId));
    }

    [UpcomingPostgresFact]
    public async Task Database_failure_rolls_back_all_removal_and_the_request_can_be_retried()
    {
        var audit = PersonalRead(userId, profileId);
        var retainedAudit = PersonalRead(userId, profileId); retainedAudit.EntityType = "Auth";
        await using (var db = Context())
        {
            db.AddRange(audit, retainedAudit);
            await db.SaveChangesAsync();
            await db.Database.ExecuteSqlRawAsync("""
                CREATE FUNCTION prevent_test_deletion() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'injected failure'; END $$;
                CREATE TRIGGER prevent_test_deletion BEFORE DELETE ON "AspNetUsers" FOR EACH ROW EXECUTE FUNCTION prevent_test_deletion();
                """);
        }
        var response = await Delete();
        Assert.Equal(HttpStatusCode.InternalServerError, response.StatusCode);
        Assert.Contains("deletion_failed", await response.Content.ReadAsStringAsync());
        await using (var db = Context())
        {
            Assert.True(await db.Users.AnyAsync(u => u.Id == userId));
            Assert.Single(await db.CustomerAddresses.ToListAsync());
            Assert.Single(await db.RefreshTokens.ToListAsync());
            Assert.Equal("Private actor", (await db.AuditEvents.SingleAsync(a => a.Id == audit.Id)).ActorName);
            Assert.True(await db.AuditEventTargets.AnyAsync(t => t.AuditEventId == audit.Id));
            var retained = await db.AuditEvents.Include(a => a.Targets).SingleAsync(a => a.Id == retainedAudit.Id);
            Assert.Equal(userId, retained.ActorUserId);
            Assert.Equal("Private actor", retained.ActorName);
            Assert.Equal(profileId.ToString(), Assert.Single(retained.Targets).TargetId);
            await db.Database.ExecuteSqlRawAsync("DROP TRIGGER prevent_test_deletion ON \"AspNetUsers\"");
        }
        Assert.Equal(HttpStatusCode.OK, (await Delete()).StatusCode);
    }

    private static AuditEvent PersonalRead(Guid actor, params Guid[] targets) => new()
    {
        Id = Guid.NewGuid(), ActorUserId = actor, ActorName = "Private actor", OccurredAt = DateTimeOffset.UtcNow,
        EntityType = "CustomerProfile", Action = "Get", Source = "FLUTTER", HttpMethod = "GET",
        StatusCode = 200, Outcome = "SUCCEEDED", Endpoint = "api/customers/profile",
        Targets = targets.Select(id => new AuditEventTarget { Id = Guid.NewGuid(), TargetType = "result", TargetId = id.ToString() }).ToList()
    };

    [UpcomingPostgresFact]
    public async Task Audit_cleanup_deletes_only_exclusive_personal_reads_and_anonymises_retained_events()
    {
        // Exercise the unchanged audit writer as well as historical records.
        Assert.Equal(HttpStatusCode.OK, (await client.GetAsync("/api/customers/profile")).StatusCode);
        var otherUser = Guid.NewGuid();
        var otherProfile = Guid.NewGuid();
        var own = PersonalRead(userId, profileId, userId);
        var noTargets = PersonalRead(userId);
        var shared = PersonalRead(userId, profileId, otherProfile);
        var other = PersonalRead(otherUser, otherProfile);
        var staff = PersonalRead(otherUser, profileId);
        var system = PersonalRead(userId, profileId); system.ActorUserId = null;
        var rejected = PersonalRead(userId, profileId); rejected.StatusCode = 403; rejected.Outcome = "REJECTED";
        var financial = PersonalRead(userId, profileId); financial.EntityType = "Orders"; financial.HttpMethod = "POST";
        var security = PersonalRead(userId); security.EntityType = "Auth";
        var unknown = PersonalRead(userId, profileId); unknown.Action = "Unknown";
        var orderId = Guid.NewGuid();
        financial.Targets.Add(new AuditEventTarget { Id = Guid.NewGuid(), TargetType = "orderId", TargetId = orderId.ToString() });
        // Multiple identifying targets of the same type must not collide after anonymisation.
        shared.Targets.Add(new AuditEventTarget { Id = Guid.NewGuid(), TargetType = "result", TargetId = userId.ToString() });
        await using (var db = Context())
        {
            db.AddRange(own, noTargets, shared, other, staff, system, rejected, financial, security, unknown);
            await db.SaveChangesAsync();
            var failure = await Assert.ThrowsAsync<PostgresException>(() => db.AuditEvents.Where(a => a.Id == own.Id).ExecuteDeleteAsync());
            Assert.Equal(PostgresErrorCodes.RestrictViolation, failure.SqlState);
        }
        Assert.Equal(HttpStatusCode.OK, (await Delete()).StatusCode);
        await using var verify = Context();
        Assert.False(await verify.AuditEvents.AnyAsync(a => a.Id == own.Id || a.Id == noTargets.Id));
        Assert.False(await verify.AuditEventTargets.AnyAsync(t => t.AuditEventId == own.Id));
        Assert.False(await verify.AuditEvents.AnyAsync(a => a.EntityType == "CustomerProfile" && a.Action == "GetPersonalInfo"));
        foreach (var original in new[] { shared, staff, system, rejected, financial, security, unknown })
        {
            var retained = await verify.AuditEvents.Include(a => a.Targets).SingleAsync(a => a.Id == original.Id);
            Assert.Equal(original.Action, retained.Action);
            Assert.Equal(original.StatusCode, retained.StatusCode);
            Assert.Equal(original.Targets.Count, retained.Targets.Count);
            Assert.DoesNotContain(retained.Targets, t => t.TargetId == profileId.ToString() || t.TargetId == userId.ToString());
            if (original.ActorUserId == userId) { Assert.Null(retained.ActorUserId); Assert.Null(retained.ActorName); }
        }
        var otherEvent = await verify.AuditEvents.Include(a => a.Targets).SingleAsync(a => a.Id == other.Id);
        Assert.Equal(otherUser, otherEvent.ActorUserId); Assert.Equal("Private actor", otherEvent.ActorName);
        Assert.Equal(otherProfile.ToString(), Assert.Single(otherEvent.Targets).TargetId);
        Assert.Equal(otherUser, (await verify.AuditEvents.SingleAsync(a => a.Id == staff.Id)).ActorUserId);
        Assert.Contains(await verify.AuditEventTargets.Where(t => t.AuditEventId == shared.Id).ToListAsync(), t => t.TargetId == otherProfile.ToString());
        Assert.Contains(await verify.AuditEventTargets.Where(t => t.AuditEventId == financial.Id).ToListAsync(), t => t.TargetId == orderId.ToString());
        // The deletion request itself must still be recorded by existing audit logging.
        Assert.True(await verify.AuditEvents.AnyAsync(a => a.EntityType == "AccountDeletion" && a.Action == "Delete" && a.StatusCode == 200));
    }

    [UpcomingPostgresFact]
    public async Task Shared_legacy_customer_and_shared_audit_targets_remain_intact()
    {
        AuditEvent audit;
        Guid customerId;
        await using (var db = Context())
        {
            customerId = (await db.UserProfiles.SingleAsync()).CustomerId!.Value;
            db.UserProfiles.Add(new UserProfile { UserId = Guid.NewGuid(), CustomerId = customerId, IsCustomer = true });
            audit = PersonalRead(userId, customerId);
            db.Add(audit);
            await db.SaveChangesAsync();
        }
        Assert.Equal(HttpStatusCode.OK, (await Delete()).StatusCode);
        await using var verify = Context();
        Assert.Equal("Private customer", (await verify.Customers.SingleAsync(c => c.Id == customerId)).CustomerName);
        Assert.Equal(customerId, (await verify.UserProfiles.SingleAsync()).CustomerId);
        Assert.Equal(customerId.ToString(), (await verify.AuditEventTargets.SingleAsync(t => t.AuditEventId == audit.Id)).TargetId);
        Assert.Null((await verify.AuditEvents.SingleAsync(a => a.Id == audit.Id)).ActorName);
    }

    [UpcomingPostgresFact]
    public async Task Deleted_phone_can_register_again_with_a_new_identity_and_no_old_data()
    {
        Assert.Equal(HttpStatusCode.OK, (await Delete()).StatusCode);
        client.DefaultRequestHeaders.Authorization = null;
        var challenge = await client.PostAsJsonAsync("/api/v1/auth/phone-otp/request", new { phoneNumber = "+97455555555", channel = "whatsapp" });
        Assert.Equal(HttpStatusCode.OK, challenge.StatusCode);
        var response = await client.PostAsJsonAsync("/api/v1/auth/phone-otp", new { phoneNumber = "+97455555555", otp = "123456" });
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        await using var db = Context();
        var user = await db.Users.SingleAsync();
        Assert.NotEqual(userId, user.Id);
        Assert.False(await db.CustomerProfiles.AnyAsync(p => p.UserId == user.Id));
    }

    [UpcomingPostgresFact]
    public async Task Another_customer_and_their_address_remain_unchanged()
    {
        var otherUser = Guid.NewGuid(); var otherProfile = Guid.NewGuid();
        await using (var db = Context())
        {
            db.Users.Add(new ApplicationUser { Id = otherUser, UserName = "other" });
            db.CustomerProfiles.Add(new CustomerProfile { Id = otherProfile, UserId = otherUser, PreferredName = "Other person" });
            db.CustomerAddresses.Add(new CustomerAddress { CustomerProfileId = otherProfile, Area = "Other area" });
            await db.SaveChangesAsync();
        }
        Assert.Equal(HttpStatusCode.OK, (await Delete()).StatusCode);
        await using var verify = Context();
        Assert.Equal("Other person", (await verify.CustomerProfiles.SingleAsync()).PreferredName);
        Assert.Equal("Other area", (await verify.CustomerAddresses.SingleAsync()).Area);
        Assert.True(await verify.Users.AnyAsync(u => u.Id == otherUser));
    }

}

// Authorization-only diagnostics tests use synthetic JWT identities and no DB.
internal sealed class NoDeletedAccounts : IDeletedAccountLookup
{
    public Task<bool> IsDeletedAsync(Guid userId, CancellationToken ct) => Task.FromResult(false);
}
