import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/tv/tv_sync.dart';
import 'package:venera/tv/widgets/tv_webdav_ready_panel.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/translations.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await AppTranslation.init();
  });

  test('the phone page reads how a sync ended', () {
    expect(const TvSyncStatus.running().wireName, 'running');
    expect(
      TvSyncStatus.of(const Res(PullSyncOutcome.upToDate)).wireName,
      'upToDate',
    );
    final failed = TvSyncStatus.of(const Res.error('offline'));
    expect(
      (failed.wireName, failed.error, failed.running),
      ('failed', 'offline', false),
    );
  });

  testWidgets('shows the saved server and how its first sync went', (
    tester,
  ) async {
    var done = 0;
    var synced = 0;
    var continued = 0;
    final doneFocus = FocusNode();
    addTearDown(doneFocus.dispose);
    Future<void> show(TvSyncStatus? status) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TvWebdavReadyPanel(
              url: 'https://dav.example/sync',
              user: 'reader',
              status: status,
              doneFocusNode: doneFocus,
              onDone: () => done++,
              onSync: () => synced++,
              onContinue: () => continued++,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await show(null);
    expect(find.text('WebDAV sync is set up'), findsOneWidget);
    expect(find.text('https://dav.example/sync'), findsOneWidget);
    expect(find.text('Username: reader'), findsOneWidget);
    expect(find.text('Not synced yet'), findsOneWidget);
    expect(doneFocus.hasFocus, isTrue);
    await tester.tap(find.text('Sync now'));
    expect(synced, 1);

    await show(const TvSyncStatus.running());
    expect(find.text('Syncing...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Sync now'), findsNothing);

    await show(const TvSyncStatus.done(PullSyncOutcome.downloaded));
    expect(
      find.text('Downloaded the latest data from the cloud'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsNothing);

    await show(const TvSyncStatus.failed('offline'));
    expect(find.text('Sync failed: offline'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(synced, 2);

    // Focus stayed on Done through every state.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(done, 1);
    await tester.tap(find.text('Continue on phone'));
    expect(continued, 1);
  });
}
