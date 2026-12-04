import 'package:venera/foundation/res.dart';
import 'package:venera/tv/tv_sync_diagnostics.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/translations.dart';

/// Every sync the TV starts pulls first, so it never publishes a library it
/// has not received yet.
Future<Res<PullSyncOutcome>> tvSync() => tvSyncDiagnosticsEnabled
    ? TvSyncDiagnostics.instance.run(DataSync().pullFirstSync)
    : DataSync().pullFirstSync();

String tvSyncOutcomeText(PullSyncOutcome outcome) => switch (outcome) {
  PullSyncOutcome.downloaded => 'Downloaded the latest data from the cloud'.tl,
  PullSyncOutcome.uploaded => 'Uploaded the changes made on this TV'.tl,
  PullSyncOutcome.upToDate => 'Already up to date'.tl,
  PullSyncOutcome.serverEmpty => 'No backups on the server yet'.tl,
};

String tvSyncMessage(Res<PullSyncOutcome> res) => res.error
    ? '${"Sync failed".tl}: ${res.errorMessage}'
    : tvSyncOutcomeText(res.data);

/// A sync started from the LAN setup page, shown on the TV and to the phone.
class TvSyncStatus {
  const TvSyncStatus.running() : outcome = null, error = null;

  const TvSyncStatus.done(PullSyncOutcome this.outcome) : error = null;

  const TvSyncStatus.failed(String this.error) : outcome = null;

  factory TvSyncStatus.of(Res<PullSyncOutcome> res) => res.error
      ? TvSyncStatus.failed(res.errorMessage ?? '')
      : TvSyncStatus.done(res.data);

  final PullSyncOutcome? outcome;
  final String? error;

  bool get running => outcome == null && error == null;

  /// Name sent to the phone page.
  String get wireName => error != null ? 'failed' : outcome?.name ?? 'running';
}
