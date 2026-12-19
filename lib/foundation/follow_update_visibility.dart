import 'package:venera/components/components.dart'
    show comicBlockedTags, comicBlockedWords, isBlocked;
import 'package:venera/foundation/background_follow_queue.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/follow_update_scope.dart';
import 'package:venera/foundation/follow_updates_scheduler.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/utils/translations.dart';

bool get hasFollowBlockRules =>
    comicBlockedWords.isNotEmpty || comicBlockedTags.isNotEmpty;

bool isFollowComicVisible(FavoriteItemWithUpdateInfo comic) =>
    isBlocked(comic) == null;

Iterable<FavoriteItemWithUpdateInfo> visibleFollowUpdates(
  List<String> folders,
) => LocalFavoritesManager()
    .getComicsWithUpdatesInfoIn(folders, onlyUpdated: true)
    .where(isFollowComicVisible);

// Notifications refer to events, independently of subsequent reads. Fetch
// merged titles and tags after writing, since progress carries the old copy.
Iterable<FavoriteItemWithUpdateInfo> _visibleEvents(
  List<String> folders,
  bool Function(FavoriteItemWithUpdateInfo) matches, {
  BackgroundFollowQueue? queue,
}) sync* {
  final comics = LocalFavoritesManager().getComicsWithUpdatesInfoIn(folders);
  for (final comic in comics.where(matches)) {
    comic.fallbackSourceName = queue?.sourceNameFor(comic.identityKey);
    if (isFollowComicVisible(comic)) yield comic;
  }
}

int visibleFollowNotificationCount({
  required List<String> folders,
  required Set<String>? updatedKeys,
  required int updated,
  required DateTime startedAt,
}) {
  if (updated == 0 || !hasFollowBlockRules) return updated;
  try {
    // A resumed task has counters but no complete set of identities.
    return _visibleEvents(
      folders,
      (comic) =>
          updatedKeys?.contains(comic.identityKey) ??
          (comic.lastUpdateEvent ?? 0) >= startedAt.millisecondsSinceEpoch,
    ).length.clamp(0, updated);
  } catch (error, stack) {
    // A notification lookup must not prevent task completion callbacks.
    Log.error('Follow update notification', error, stack);
    return 0;
  }
}

Future<void> notifyPendingFollowUpdates(BackgroundFollowQueue queue) async {
  final pending = queue.pending;
  if (pending.isEmpty) return;
  if (hasFollowBlockRules) {
    if (!LocalFavoritesManager().isInitialized) return;
    final Set<String> visible;
    try {
      visible = _visibleEvents(
        FollowUpdateScope.folders(),
        (comic) => pending.contains(comic.identityKey),
        queue: queue,
      ).map((comic) => comic.identityKey).toSet();
    } catch (error, stack) {
      // Leave the queue intact for a later retry.
      Log.error('Follow update notification', error, stack);
      return;
    }
    // Retire suppressed events even if the OS refuses the visible ones.
    final suppressed = pending.difference(visible);
    if (suppressed.isNotEmpty) queue.acknowledge(suppressed);
  }
  final remaining = queue.pending;
  if (remaining.isEmpty) return;
  final sent = await FollowUpdatesScheduler.channel.invokeMethod<bool>('notify', {
    'status':
        '${"Follow Updates".tl} · ${"@c updates".tlParams({'c': remaining.length})}',
  });
  if (sent == true) queue.acknowledge(remaining);
}
