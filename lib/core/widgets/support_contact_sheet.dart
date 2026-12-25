import 'package:diet_time/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

const supportPhoneNumber = '+974 72057575';
const _supportPhoneDigits = '97472057575';

Uri supportWhatsAppUri(String message) =>
    Uri.https('wa.me', '/$_supportPhoneDigits', {'text': message});

Future<void> showSupportContactSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => const _SupportContactSheet(),
    );

class _SupportContactSheet extends StatelessWidget {
  const _SupportContactSheet();

  Future<void> _open(BuildContext context, Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } on PlatformException {
      // Keep the number available to copy when no app can handle the link.
    }
    if (!context.mounted) return;
    final copy = AppLocalizations.of(context);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(copy.supportLaunchFailed)));
  }

  @override
  Widget build(BuildContext context) {
    final copy = AppLocalizations.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              copy.customerContactSupport,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            const SelectableText(
              supportPhoneNumber,
              textDirection: TextDirection.ltr,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const ValueKey('supportWhatsApp'),
              onPressed: () => _open(
                context,
                supportWhatsAppUri(copy.supportPrefilledMessage),
              ),
              icon: const Icon(Icons.chat_outlined),
              label: Text(copy.supportWhatsApp),
            ),
            OutlinedButton.icon(
              key: const ValueKey('supportCall'),
              onPressed: () => _open(
                context,
                Uri(scheme: 'tel', path: '+$_supportPhoneDigits'),
              ),
              icon: const Icon(Icons.call_outlined),
              label: Text(copy.supportCall),
            ),
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(
                  const ClipboardData(text: '+$_supportPhoneDigits'),
                );
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(copy.supportNumberCopied)),
                );
              },
              icon: const Icon(Icons.copy_outlined),
              label: Text(copy.supportCopyNumber),
            ),
          ],
        ),
      ),
    );
  }
}
