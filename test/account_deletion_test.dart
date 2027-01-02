import 'dart:async';
import 'package:diet_time/app/router/app_router.dart';
import 'package:diet_time/core/network/api_client.dart';
import 'package:diet_time/core/storage/secure_storage_service.dart';
import 'package:diet_time/features/authentication/data/mock_authentication_service.dart';
import 'package:diet_time/features/dashboard/presentation/customer_profile_controller.dart';
import 'package:diet_time/features/dashboard/data/customer_account_profile_repository.dart';
import 'package:diet_time/features/dashboard/domain/customer_account_profile.dart';
import 'package:diet_time/features/personalization/presentation/personalization_controller.dart';
import 'package:diet_time/features/dashboard/presentation/customer_dashboard_controller.dart';
import 'package:diet_time/features/dashboard/presentation/customer_dashboard_screen.dart';
import 'package:go_router/go_router.dart';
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
    'an in-flight profile response cannot restore personal data after deletion cleanup',
    () async {
      SharedPreferences.setMockInitialValues({});
      final pending = Completer<CustomerAccountProfile>();
      final container = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(_MemoryStorage()),
          authenticationServiceProvider.overrideWithValue(
            MockAuthenticationService(),
          ),
          customerAccountProfileRepositoryProvider.overrideWithValue(
            _PendingProfile(pending.future),
          ),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(
        customerProfileControllerProvider.notifier,
      );
      final loading = controller.load();
      await controller.clearDeletedAccount();
      pending.complete(
        const CustomerAccountProfile(
          id: 'deleted',
          fullName: 'Private name',
          mobileNumber: '+97455555555',
        ),
      );
      await loading;
      expect(container.read(customerProfileControllerProvider).profile, isNull);
      expect(
        container.read(personalizationControllerProvider).preferredName,
        isNull,
      );
    },
  );
  testWidgets(
    'full deletion clears the device, replaces navigation and shows success without a status request',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _Api();
      final storage = _MemoryStorage();
      final router = GoRouter(
        initialLocation: AppRoutes.home,
        routes: [
          GoRoute(
            path: AppRoutes.home,
            builder: (_, _) => const CustomerDashboardScreen(),
          ),
          GoRoute(
            path: AppRoutes.phoneLogin,
            builder: (_, _) => const Scaffold(body: Text('Existing login')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(storage),
            authenticationServiceProvider.overrideWithValue(
              MockAuthenticationService(),
            ),
            customerDashboardControllerProvider.overrideWith(
              _DeletionDashboard.new,
            ),
            customerProfileControllerProvider.overrideWith(
              _DeletionProfile.new,
            ),
            accountDeletionRepositoryProvider.overrideWithValue(
              AccountDeletionRepository(api, () async => 'token'),
            ),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dashboardProfileTab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('deleteCustomerAccount')));
      await tester.pumpAndSettle();
      expect(api.requests, isEmpty);
      await tester.tap(find.byKey(const ValueKey('confirmDeleteAccount')));
      await tester.pumpAndSettle();
      expect(find.text('Existing login'), findsOneWidget);
      expect(
        find.text('Your account has been successfully deleted.'),
        findsOneWidget,
      );
      expect(router.canPop(), isFalse);
      expect(storage.values, isEmpty);
      expect(api.requests, ['DELETE']);
      await tester.pumpWidget(const SizedBox());
    },
  );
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
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(api.deletes, 1);
      expect(api.requests, ['DELETE']);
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
    'accepted or malformed responses never trigger successful cleanup',
    () async {
      final api = _Api()
        ..deleteResponse = const ApiResponse(
          statusCode: 202,
          body: {
            'data': {'status': 'pending'},
          },
        );
      final repository = AccountDeletionRepository(api, () async => 'token');
      await expectLater(repository.delete(), throwsA(isA<ApiException>()));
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
      expect(api.requests, isEmpty);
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
    expect(api.requests, ['DELETE']);
    expect(cleaned, isTrue);
    expect(find.byType(AccountDeletionDialog), findsNothing);
  });

  testWidgets('confirmation explains existing orders without status checks', (
    tester,
  ) async {
    final api = _Api();
    var cleaned = false;
    await _open(tester, api, 'en', () async {
      cleaned = true;
    });
    expect(
      find.textContaining(
        'will not automatically cancel them or issue refunds',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('will be permanently deleted'), findsOneWidget);
    expect(find.text('Check status'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(api.requests, isEmpty);
    expect(cleaned, isFalse);
  });

  testWidgets('network interruption and expired auth preserve local state', (
    tester,
  ) async {
    for (final failure in [
      ApiFailure.network,
      ApiFailure.timeout,
      ApiFailure.server,
      ApiFailure.unauthorized,
    ]) {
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
          failure == ApiFailure.unauthorized
              ? 'session has expired'
              : 'check your connection',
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
  final requests = <String>[];
  ApiFailure? failure;
  Completer<ApiResponse>? pending;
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
    requests.add(method);
    if (method == 'DELETE') {
      deletes++;
      if (failure != null) throw ApiException(failure!);
      return pending?.future ?? deleteResponse;
    }
    throw StateError(
      'Only an explicit DELETE is allowed for account deletion.',
    );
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

class _DeletionDashboard extends CustomerDashboardController {
  @override
  CustomerDashboardState build() => const DashboardNoOrders();
  @override
  Future<void> initialize({String? profileId, bool force = false}) async {}
}

class _DeletionProfile extends CustomerProfileController {
  @override
  CustomerProfileState build() => const CustomerProfileState(hasLoaded: true);
  @override
  Future<void> load({bool force = false}) async {}
}

class _PendingProfile implements CustomerAccountProfileRepository {
  const _PendingProfile(this.profile);
  final Future<CustomerAccountProfile> profile;
  @override
  Future<CustomerAccountProfile> getProfile() => profile;
  @override
  Future<CustomerAccountProfile> updateProfile(
    UpdateCustomerProfileRequest request,
  ) => throw UnimplementedError();
}
