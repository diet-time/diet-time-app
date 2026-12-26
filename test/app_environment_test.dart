import 'package:diet_time/core/config/app_environment.dart';
import 'package:diet_time/core/network/api_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final distribution in ['sandbox', 'development']) {
    test(
      '$distribution iOS releases use staging despite an override',
      () async {
        expect(
          await AppEnvironment.resolveApiBaseUrl(
            isIosRelease: true,
            readDistribution: () async => distribution,
            apiBaseUrlOverride: AppEnvironment.productionApiBaseUrl,
          ),
          AppEnvironment.stagingApiBaseUrl,
        );
      },
    );
  }

  test('App Store releases use live despite a staging override', () async {
    expect(
      await AppEnvironment.resolveApiBaseUrl(
        isIosRelease: true,
        readDistribution: () async => 'production',
        apiBaseUrlOverride: AppEnvironment.stagingApiBaseUrl,
      ),
      AppEnvironment.productionApiBaseUrl,
    );
  });

  for (final distribution in [null, '', 'unknown']) {
    test('unknown distribution $distribution does not choose a backend', () {
      expect(
        AppEnvironment.resolveApiBaseUrl(
          isIosRelease: true,
          readDistribution: () async => distribution,
        ),
        throwsStateError,
      );
    });
  }

  test('native detection failure does not fall back to another backend', () {
    expect(
      AppEnvironment.resolveApiBaseUrl(
        isIosRelease: true,
        readDistribution: () async =>
            throw PlatformException(code: 'DISTRIBUTION_UNAVAILABLE'),
      ),
      throwsA(isA<PlatformException>()),
    );
  });

  test(
    'local and non-iOS builds default to staging without Apple calls',
    () async {
      expect(
        await AppEnvironment.resolveApiBaseUrl(
          isIosRelease: false,
          readDistribution: () => throw StateError('Must not be called'),
          apiBaseUrlOverride: '',
        ),
        AppEnvironment.stagingApiBaseUrl,
      );
    },
  );

  test('local and Android API_BASE_URL overrides remain supported', () async {
    expect(
      await AppEnvironment.resolveApiBaseUrl(
        isIosRelease: false,
        readDistribution: () => throw StateError('Must not be called'),
        apiBaseUrlOverride: 'https://local.example',
      ),
      'https://local.example',
    );
  });

  test('API clients retain runtime defaults and explicit test URLs', () async {
    await AppEnvironment.initialize();
    final defaultClient = ApiClient();
    final explicitClient = ApiClient(baseUrl: 'https://test.example');
    addTearDown(defaultClient.close);
    addTearDown(explicitClient.close);
    expect(defaultClient.baseUrl, AppEnvironment.apiBaseUrl);
    expect(explicitClient.baseUrl, 'https://test.example');
  });
}
