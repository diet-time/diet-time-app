import 'package:diet_time/app/localization/customer_copy.dart';
import 'package:diet_time/core/network/api_client.dart';
import 'package:diet_time/features/dashboard/data/account_deletion_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class AccountDeletionDialog extends ConsumerStatefulWidget {
  const AccountDeletionDialog({required this.onCompleted, super.key});
  final Future<void> Function() onCompleted;

  @override
  ConsumerState<AccountDeletionDialog> createState() =>
      _AccountDeletionDialogState();
}

class _AccountDeletionDialogState extends ConsumerState<AccountDeletionDialog> {
  bool _busy = false;
  bool _deleted = false;
  String? _error;

  Future<void> _delete() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_deleted) {
        await ref.read(accountDeletionRepositoryProvider).delete();
        _deleted = true;
      }
      // Once deletion succeeds, retry only device cleanup, without another API call.
      await widget.onCompleted();
      if (mounted) Navigator.pop(context, true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _deleted
            ? 'Your account has been deleted. Local cleanup could not finish. Please retry to clear this device.'
            : error is ApiException && error.failure == ApiFailure.unauthorized
            ? 'Your session has expired. Please sign in again to delete your account.'
            : 'Unable to delete your account. Please check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    String copy(String text) => context.customerCopy(text);
    return PopScope(
      canPop: !_busy && !_deleted,
      child: AlertDialog(
        title: Text(copy('Delete your account?')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                copy(
                  'Your account and associated personal information will be permanently deleted, except for records we are legally required to retain. This action cannot be undone.',
                ),
              ),
              const SizedBox(height: 16),
              Text(
                copy(
                  'If you have active subscriptions or orders, deletion will not automatically cancel them or issue refunds. Existing order records, meal selections and schedules will remain, but your personal and delivery details will be removed and you will lose access to manage these orders.',
                ),
              ),
              if (_busy) ...[
                const SizedBox(height: 16),
                const Center(child: CircularProgressIndicator()),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  copy(_error!),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy || _deleted
                ? null
                : () => Navigator.pop(context, false),
            child: Text(copy('Keep My Account')),
          ),
          FilledButton(
            key: const ValueKey('confirmDeleteAccount'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB34A48),
            ),
            onPressed: _busy ? null : _delete,
            child: Text(copy(_deleted ? 'Retry' : 'Delete My Account')),
          ),
        ],
      ),
    );
  }
}
