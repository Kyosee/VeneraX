import 'dart:convert';

/// Chapter acknowledgements survive temporary removals and cross-device sync.
class ChapterFollowState {
  ChapterFollowState({
    required this.mode,
    required this.known,
    required this.read,
    required this.dateUnread,
    Set<String>? updates,
  }) : updates = updates ?? {};

  String mode;
  final Set<String> known;
  final Set<String> read;
  final Set<String> updates;
  bool dateUnread;

  bool get hasUnread => dateUnread || updates.any((id) => !read.contains(id));

  static ChapterFollowState? decode(String? value) {
    if (value == null) return null;
    try {
      final json = jsonDecode(value) as Map;
      if (json['mode'] != 'date' && json['mode'] != 'chapter') return null;
      if (json['dateUnread'] is! bool) return null;
      final state = ChapterFollowState(
        mode: json['mode'] as String,
        known: (json['known'] as List).cast<String>().toSet(),
        read: (json['read'] as List).cast<String>().toSet(),
        updates: (json['updates'] as List).cast<String>().toSet(),
        dateUnread: json['dateUnread'] as bool,
      );
      if (state.known.isEmpty ||
          state.known.any((id) => id.trim().isEmpty) ||
          !state.known.containsAll(state.read) ||
          !state.known.containsAll(state.updates)) {
        return null;
      }
      return state;
    } on FormatException {
      return null;
    } on TypeError {
      // Treat damaged bookkeeping as legacy data; preserve the stored badge.
      return null;
    }
  }

  String encode() => jsonEncode({
    'mode': mode,
    'known': known.toList(),
    'read': read.toList(),
    'updates': updates.toList(),
    'dateUnread': dateUnread,
  });

  /// Initialization records the catalog without asserting a user read.
  bool check(Set<String> current, {required bool initialize}) {
    final added = current.difference(known);
    known.addAll(added);
    if (!initialize) updates.addAll(added);
    mode = 'chapter';
    return !initialize && added.isNotEmpty;
  }

  void markRead() {
    read.addAll(known);
    dateUnread = false;
  }

  void merge(ChapterFollowState other) {
    known.addAll(other.known);
    read.addAll(other.read);
    updates.addAll(other.updates);
  }
}
