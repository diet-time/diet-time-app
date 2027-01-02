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

class AccountDeletionRepository {
  const AccountDeletionRepository(this.client, this.accessToken);
  final ApiClient client;
  final Future<String?> Function() accessToken;

  Future<void> delete() async {
    final token = await accessToken();
    if (token == null || token.isEmpty) {
      throw const ApiException(ApiFailure.unauthorized);
    }
    final response = await client.request(
      method: 'DELETE',
      path: ApiEndpoints.deleteAccount,
      headers: {'Authorization': 'Bearer $token'},
      body: {'confirmDeletion': true},
    );
    if (!response.isSuccess) throw ApiException.fromResponse(response);
    final data = response.body['data'];
    if (response.statusCode != 200 ||
        data is! Map ||
        data['status'] != 'completed') {
      throw const ApiException(ApiFailure.invalidResponse);
    }
  }
}
