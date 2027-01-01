import 'package:diet_time/core/network/api_client.dart';
import 'package:diet_time/core/network/api_endpoints.dart';
import 'package:diet_time/core/storage/secure_storage_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final accountDeletionRepositoryProvider = Provider<AccountDeletionRepository>(
  (ref) => AccountDeletionRepository(
    ref.watch(apiClientProvider),
    () => ref
        .read(secureStorageServiceProvider)
        .read(SecureStorageService.accessTokenKey),
  ),
);

class AccountDeletionStatus {
  const AccountDeletionStatus({
    required this.status,
    this.activeSubscriptions = 0,
    this.pendingOrders = 0,
    this.outstandingPayments = 0,
    this.scheduledThrough,
  });

  final String status;
  final int activeSubscriptions, pendingOrders, outstandingPayments;
  final String? scheduledThrough;
  bool get completed => status == 'completed';

  factory AccountDeletionStatus.fromJson(Map<String, dynamic> json) {
    final status = json['status'];
    if (!const {'ready', 'pending', 'completed'}.contains(status)) {
      throw const ApiException(ApiFailure.invalidResponse);
    }
    return AccountDeletionStatus(
      status: status as String,
      activeSubscriptions: (json['activeSubscriptions'] as num?)?.toInt() ?? 0,
      pendingOrders: (json['pendingOrders'] as num?)?.toInt() ?? 0,
      outstandingPayments: (json['outstandingPayments'] as num?)?.toInt() ?? 0,
      scheduledThrough: json['scheduledThrough'] as String?,
    );
  }
}

class AccountDeletionRepository {
  const AccountDeletionRepository(this.client, this.accessToken);
  final ApiClient client;
  final Future<String?> Function() accessToken;

  Future<AccountDeletionStatus> status() => _request(false);
  Future<AccountDeletionStatus> delete() => _request(true);

  Future<AccountDeletionStatus> _request(bool delete) async {
    final token = await accessToken();
    if (token == null || token.isEmpty) {
      throw const ApiException(ApiFailure.unauthorized);
    }
    final response = await client.request(
      method: delete ? 'DELETE' : 'GET',
      path: delete
          ? ApiEndpoints.deleteAccount
          : ApiEndpoints.accountDeletionStatus,
      headers: {'Authorization': 'Bearer $token'},
      body: delete ? {'confirmDeletion': true} : null,
    );
    if (!response.isSuccess) throw ApiException.fromResponse(response);
    final data = response.body['data'];
    if (data is! Map<String, dynamic>) {
      throw const ApiException(ApiFailure.invalidResponse);
    }
    final result = AccountDeletionStatus.fromJson(data);
    // An accepted request is never interpreted as a completed deletion.
    if (response.statusCode == 202 && result.completed) {
      throw const ApiException(ApiFailure.invalidResponse);
    }
    return result;
  }
}
