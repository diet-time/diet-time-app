import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract final class AppEnvironment {
  static const stagingApiBaseUrl =
      'https://diet-time-api-staging.up.railway.app';
  static const productionApiBaseUrl =
      'https://diet-time-api-live.up.railway.app';
  static const _override = String.fromEnvironment('API_BASE_URL');
  static const _channel = MethodChannel('com.diettime.app/environment');
  static String? _resolvedApiBaseUrl;

  static bool get _isIosRelease =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS && kReleaseMode;

  static String get apiBaseUrl {
    if (_resolvedApiBaseUrl case final url?) return url;
    if (_isIosRelease) {
      throw StateError('Initialize the iOS distribution before using the API.');
    }
    return _override.isEmpty ? stagingApiBaseUrl : _override;
  }

  /// Complete before creating providers, repositories, or image requests.
  static Future<void> initialize() async {
    _resolvedApiBaseUrl = await resolveApiBaseUrl(
      isIosRelease: _isIosRelease,
      readDistribution: () => _channel
          .invokeMethod<String>('distribution')
          .timeout(const Duration(seconds: 15)),
    );
  }

  @visibleForTesting
  static Future<String> resolveApiBaseUrl({
    required bool isIosRelease,
    required Future<String?> Function() readDistribution,
    String apiBaseUrlOverride = _override,
  }) async {
    if (!isIosRelease) {
      return apiBaseUrlOverride.isEmpty
          ? stagingApiBaseUrl
          : apiBaseUrlOverride;
    }
    // Distributed iOS builds cannot override the destination with a build flag.
    return switch (await readDistribution()) {
      'production' => productionApiBaseUrl,
      'sandbox' || 'development' => stagingApiBaseUrl,
      _ => throw StateError('Unable to identify the iOS distribution.'),
    };
  }
}
