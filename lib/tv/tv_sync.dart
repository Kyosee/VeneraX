import 'package:venera/foundation/res.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/translations.dart';

/// Every sync the TV starts pulls first, so it never publishes a library it
/// has not received yet.
Future<Res<PullSyncOutcome>> tvSync() => DataSync().pullFirstSync();

String tvSyncOutcomeText(PullSyncOutcome outcome) => switch (outcome) {
  PullSyncOutcome.downloaded => 'Downloaded the latest data from the cloud'.tl,
  PullSyncOutcome.uploaded => 'Uploaded the changes made on this TV'.tl,
  PullSyncOutcome.upToDate => 'Already up to date'.tl,
  PullSyncOutcome.serverEmpty => 'No backups on the server yet'.tl,
};

String tvSyncMessage(Res<PullSyncOutcome> res) => res.error
    ? '${"Sync failed".tl}: ${res.errorMessage}'
    : tvSyncOutcomeText(res.data);
