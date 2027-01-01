import 'dart:async';
import 'package:diet_time/core/network/api_client.dart';
import 'package:diet_time/core/storage/secure_storage_service.dart';
import 'package:diet_time/features/authentication/data/mock_authentication_service.dart';
import 'package:diet_time/features/dashboard/presentation/customer_profile_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:diet_time/features/dashboard/data/account_deletion_repository.dart';
import 'package:diet_time/features/dashboard/presentation/account_deletion_dialog.dart';
import 'package:diet_time/features/dashboard/presentation/customer_profile_tab.dart';
import 'package:diet_time/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'completed deletion removes credentials, questionnaire caches and customer preferences',
    () async {
      SharedPreferences.setMockInitialValues({
        'profileDisplayName': 'Private name',
        'profileDisplayNameCaptured': true,
        'hasCompletedPersonalization': true,
        'hasCompletedProfile': true,
        'preferredLanguage': 'ar',
      });
      final storage = _MemoryStorage();
      final container = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          authenticationServiceProvider.overrideWithValue(
            MockAuthenticationService(),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(customerProfileControllerProvider.notifier)
          .clearDeletedAccount();
      expect(storage.values, isEmpty);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString('profileDisplayName'), isNull);
      expect(preferences.getBool('hasCompletedProfile'), isNull);
      expect(preferences.getString('preferredLanguage'), 'ar');
    },
  );

  testWidgets(
    'cleanup failures retry locally after confirmed server deletion',
    (tester) async {
      final api = _Api();
      var attempts = 0;
      await _open(tester, api, 'en', () async {
        attempts++;
        if (attempts == 1) throw StateError('storage unavailable');
      });
      await tester.tap(find.byKey(const ValueKey('confirmDeleteAccount')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Local cleanup could not finish'),
        findsOneWidget,
      );
      await tester.tap(find.text('Check status'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(api.deletes, 1);
      expect(find.byType(AccountDeletionDialog), findsNothing);
    },
  );
  test('DELETE uses token identity and explicit confirmation only', () async {
    final api = _Api();
    await AccountDeletionRepository(api, () async => 'token').delete();
    expect(api.method, 'DELETE');
    expect(api.path, '/api/customers/me');
    expect(api.headers, {'Authorization': 'Bearer token'});
    expect(api.body, {'confirmDeletion': true});
  });

  test(
    'accepted responses stay pending and malformed responses fail closed',
    () async {
      final api = _Api()
        ..deleteResponse = const ApiResponse(
          statusCode: 202,
          body: {
            'data': {'status': 'pending'},
          },
        );
      final repository = AccountDeletionRepository(api, () async => 'token');
      expect((await repository.delete()).completed, isFalse);
      api.deleteResponse = const ApiResponse(
        statusCode: 202,
        body: {
          'data': {'status': 'completed'},
        },
      );
      await expectLater(repository.delete(), throwsA(isA<ApiException>()));
      api.deleteResponse = const ApiResponse(statusCode: 200, body: {});
      await expectLater(repository.delete(), throwsA(isA<ApiException>()));
    },
  );

  test('missing authentication never sends a deletion request', () async {
    final api = _Api();
    await expectLater(
      AccountDeletionRepository(api, () async => null).delete(),
      throwsA(isA<ApiException>()),
    );
    expect(api.method, isNull);
  });

  testWidgets(
    'delete option appears below Logout without moving profile rows',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomerProfileTab(
              onBack: () {},
              onEditAddress: () {},
              onEditProfile: () {},
              onQuestionnaire: () {},
              onLogout: () {},
              onDeleteAccount: () {},
            ),
          ),
        ),
      );
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('deleteCustomerAccount')))
            .dy,
        greaterThan(
          tester.getTopLeft(find.byKey(const ValueKey('logoutCustomer'))).dy,
        ),
      );
    },
  );

  for (final language in ['en', 'ar']) {
    testWidgets('explicit confirmation and keep account work in $language', (
      tester,
    ) async {
      final api = _Api();
      var cleaned = false;
      await _open(tester, api, language, () async {
        cleaned = true;
      });
      expect(api.deletes, 0);
      expect(
        find.text(
          language == 'ar' ? 'هل تريد حذف حسابك؟' : 'Delete your account?',
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.text(language == 'ar' ? 'الاحتفاظ بحسابي' : 'Keep My Account'),
      );
      await tester.pumpAndSettle();
      expect(api.deletes, 0);
      expect(cleaned, isFalse);
    });
  }

  testWidgets('success clears state only after completed receipt', (
    tester,
  ) async {
    final api = _Api();
    var cleaned = false;
    await _open(tester, api, 'en', () async {
      cleaned = true;
    });
    await tester.tap(find.byKey(const ValueKey('confirmDeleteAccount')));
    await tester.pumpAndSettle();
    expect(api.deletes, 1);
    expect(cleaned, isTrue);
    expect(find.byType(AccountDeletionDialog), findsNothing);
  });

  testWidgets('pending request displays counts and timeframe without cleanup', (
    tester,
  ) async {
    final api = _Api()
      ..deleteResponse = const ApiResponse(
        statusCode: 202,
        body: {
          'data': {
            'status': 'pending',
            'activeSubscriptions': 2,
            'pendingOrders': 1,
            'outstandingPayments': 1,
          },
        },
      );
    var cleaned = false;
    await _open(tester, api, 'en', () async {
      cleaned = true;
    });
    await tester.tap(find.byKey(const ValueKey('confirmDeleteAccount')));
    await tester.pumpAndSettle();
    expect(find.text('Account deletion pending'), findsOneWidget);
    expect(find.text('Active subscriptions: 2'), findsOneWidget);
    expect(find.textContaining('24 hours'), findsOneWidget);
    expect(cleaned, isFalse);
  });

  testWidgets('network interruption and expired auth preserve local state', (
    tester,
  ) async {
    for (final failure in [ApiFailure.network, ApiFailure.unauthorized]) {
      final api = _Api()..failure = failure;
      var cleaned = false;
      await _open(tester, api, 'en', () async {
        cleaned = true;
      });
      await tester.tap(find.byKey(const ValueKey('confirmDeleteAccount')));
      await tester.pumpAndSettle();
      expect(cleaned, isFalse);
      expect(
        find.textContaining(
          failure == ApiFailure.network
              ? 'check your connection'
              : 'session has expired',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Keep My Account'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'in-flight deletion disables duplicate confirmation and closing',
    (tester) async {
      final api = _Api()..pending = Completer<ApiResponse>();
      await _open(tester, api, 'en', () async {});
      await tester.tap(find.byKey(const ValueKey('confirmDeleteAccount')));
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('confirmDeleteAccount')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Keep My Account'),
            )
            .onPressed,
        isNull,
      );
      expect(api.deletes, 1);
      api.pending!.complete(
        const ApiResponse(
          statusCode: 200,
          body: {
            'data': {'status': 'completed'},
          },
        ),
      );
      await tester.pumpAndSettle();
    },
  );
}

Future<void> _open(
  WidgetTester tester,
  _Api api,
  String language,
  Future<void> Function() onCompleted,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        accountDeletionRepositoryProvider.overrideWithValue(
          AccountDeletionRepository(api, () async => 'token'),
        ),
      ],
      child: MaterialApp(
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                barrierDismissible: false,
                builder: (_) => AccountDeletionDialog(onCompleted: onCompleted),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

class _Api extends ApiClient {
  String? method, path;
  Map<String, String>? headers;
  Map<String, dynamic>? body;
  int deletes = 0;
  ApiFailure? failure;
  Completer<ApiResponse>? pending;
  ApiResponse response = const ApiResponse(
    statusCode: 200,
    body: {
      'data': {'status': 'ready'},
    },
  );
  ApiResponse deleteResponse = const ApiResponse(
    statusCode: 200,
    body: {
      'data': {'status': 'completed'},
    },
  );
  @override
  Future<ApiResponse> request({
    required String method,
    required String path,
    Map<String, String> queryParameters = const {},
    Map<String, String> headers = const {},
    Map<String, dynamic>? body,
  }) async {
    this.method = method;
    this.path = path;
    this.headers = headers;
    this.body = body;
    if (method == 'DELETE') {
      deletes++;
      if (failure != null) throw ApiException(failure!);
      return pending?.future ?? deleteResponse;
    }
    return response;
  }
}

class _MemoryStorage extends SecureStorageService {
  final values = <String, String>{
    'accessToken': 'token',
    'refreshToken': 'refresh',
    'authenticatedUserId': 'user',
    'questionnaire.user.user': 'private questionnaire',
    'questionnaire.guest': 'private draft',
  };
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<void> clear() async => values.clear();
}
