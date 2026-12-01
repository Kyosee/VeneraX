import 'package:flutter/material.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/tv_sync.dart';
import 'package:venera/utils/translations.dart';

/// Shown on the LAN setup page once the TV saved a WebDAV server from the
/// phone, so the user can see that setup finished and how the first sync went.
class TvWebdavReadyPanel extends StatelessWidget {
  const TvWebdavReadyPanel({
    super.key,
    required this.url,
    required this.user,
    required this.status,
    required this.onDone,
    required this.onSync,
    required this.onContinue,
    this.doneFocusNode,
  });

  final String url;
  final String user;

  /// Null until a sync is started.
  final TvSyncStatus? status;
  final VoidCallback onDone;
  final VoidCallback onSync;
  final VoidCallback onContinue;
  final FocusNode? doneFocusNode;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final status = this.status;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded, size: 34, color: colors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text('WebDAV sync is set up'.tl, style: text.titleLarge),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            url,
            style: text.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            '${"Username".tl}: ${user.isEmpty ? "-" : user}',
            style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 18),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 22,
                  child: status != null && status.running
                      ? const CircularProgressIndicator(strokeWidth: 2.4)
                      : Icon(
                          status == null
                              ? Icons.cloud_outlined
                              : status.error != null
                              ? Icons.sync_problem_rounded
                              : Icons.cloud_done_rounded,
                          size: 22,
                          color: status?.error != null
                              ? colors.error
                              : colors.primary,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    status == null
                        ? 'Not synced yet'.tl
                        : status.running
                        ? 'Syncing...'.tl
                        : status.error != null
                        ? '${"Sync failed".tl}: ${status.error}'
                        : tvSyncOutcomeText(status.outcome!),
                    style: text.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              TvFocusButton(
                focusNode: doneFocusNode,
                autofocus: true,
                icon: Icons.check_rounded,
                label: 'Done'.tl,
                variant: TvButtonVariant.primary,
                onPressed: onDone,
              ),
              if (status == null || status.error != null)
                TvFocusButton(
                  icon: Icons.sync_rounded,
                  label: (status == null ? 'Sync now' : 'Retry').tl,
                  onPressed: onSync,
                ),
              TvFocusButton(
                icon: Icons.qr_code_2_rounded,
                label: 'Continue on phone'.tl,
                onPressed: onContinue,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
