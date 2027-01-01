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
  AccountDeletionStatus? _status;
  bool _busy = true;
  String? _error;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _request(false));
  }

  Future<void> _request(bool delete) async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repository = ref.read(accountDeletionRepositoryProvider);
      final result = _completed
          ? const AccountDeletionStatus(status: 'completed')
          : await (delete ? repository.delete() : repository.status());
      if (!mounted) return;
      if (result.completed) {
        _completed = true;
        await widget.onCompleted();
        if (!mounted) return;
        Navigator.pop(context, true);
        return;
      }
      setState(() {
        _status = result;
        _busy = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _completed
            ? 'Your account has been deleted. Local cleanup could not finish. Please retry to clear this device.'
            : error is ApiException && error.failure == ApiFailure.unauthorized
            ? 'Your session has expired. Please sign in again to delete your account.'
            : 'Unable to confirm deletion. Please check your connection and try again. Your account may already be processing; retry to check its status.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    String copy(String text) => context.customerCopy(text);
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(
          copy(
            _completed
                ? 'Account deleted successfully'
                : status?.status == 'pending'
                ? 'Account deletion pending'
                : 'Delete your account?',
          ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                copy(
                  'Permanently deleting your account will remove your profile and associated personal information, subject to any legally required data retention. This action cannot be undone.',
                ),
              ),
              const SizedBox(height: 16),
              if (_busy) const Center(child: CircularProgressIndicator()),
              if (status != null) ...[
                Text(
                  '${copy('Active subscriptions')}: ${status.activeSubscriptions}',
                ),
                Text('${copy('Pending orders')}: ${status.pendingOrders}'),
                Text(
                  '${copy('Outstanding payments')}: ${status.outstandingPayments}',
                ),
                if (status.scheduledThrough != null)
                  Text(
                    '${copy('Currently scheduled through')}: ${status.scheduledThrough}',
                  ),
                const SizedBox(height: 12),
                Text(
                  copy(
                    'Subscriptions and orders continue under their existing terms. Deletion does not cancel them or issue refunds. If obligations remain, your request is saved and checked hourly. Deletion is expected within 24 hours after all orders, subscriptions and payment obligations are resolved. Schedule changes may extend this timeframe. You can check the status here.',
                  ),
                ),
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
            onPressed: _busy || _completed
                ? null
                : () => Navigator.pop(context, false),
            child: Text(
              copy(status?.status == 'pending' ? 'Close' : 'Keep My Account'),
            ),
          ),
          if (_error != null || status?.status == 'pending')
            TextButton(
              onPressed: _busy ? null : () => _request(false),
              child: Text(copy('Check status')),
            )
          else
            FilledButton(
              key: const ValueKey('confirmDeleteAccount'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB34A48),
              ),
              onPressed: _busy || status == null ? null : () => _request(true),
              child: Text(copy('Delete My Account')),
            ),
        ],
      ),
    );
  }
}
