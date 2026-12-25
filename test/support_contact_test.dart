import 'package:diet_time/core/widgets/support_contact_sheet.dart';
import 'package:diet_time/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final language in ['en', 'ar']) {
    testWidgets('support launches a localized WhatsApp draft ($language)', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return true;
      });
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      });
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSupportContactSheet(context),
                child: const Text('Support'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Support'));
      await tester.pumpAndSettle();
      expect(find.text(supportPhoneNumber), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('supportWhatsApp')));
      await tester.pumpAndSettle();
      final uri = Uri.parse((calls.single.arguments as Map)['url'] as String);
      expect(uri.scheme, 'https');
      expect(uri.host, 'wa.me');
      expect(uri.path, '/97472057575');
      expect(
        uri.queryParameters['text'],
        lookupAppLocalizations(Locale(language)).supportPrefilledMessage,
      );
      calls.clear();
      await tester.tap(find.byKey(const ValueKey('supportCall')));
      await tester.pumpAndSettle();
      expect((calls.single.arguments as Map)['url'], 'tel:+97472057575');
      expect(tester.takeException(), isNull);
    });
  }
}
