import 'package:uuid/uuid.dart';
import 'package:venera/foundation/image_translation/llm_translator.dart';

class _Glossary {
  _Glossary(
    this.terms,
    this.blocked, {
    this.id,
    this.sourceLang,
    this.targetLang,
  });

  final Map<String, String> terms;
  final Set<String> blocked;
  String? id;
  String? sourceLang;
  String? targetLang;

  _Glossary copy() => _Glossary(Map.of(terms), Set.of(blocked));
}

/// Shared tables own their terms; comic identities only select a table.
class ComicGlossaries {
  static const termsKey = 'imageTranslationComicGlossary';
  static const blockedKey = 'imageTranslationBlockedTerms';
  static const groupsKey = 'imageTranslationGlossaryGroups';
  static const keys = [termsKey, blockedKey, groupsKey];
  static const maxEntries = 10000;

  final _comics = <String, _Glossary>{};

  /// Reject malformed backups before replacing any healthy local table.
  static void validateBackup(Map data) {
    Never invalid() =>
        throw const FormatException('Invalid glossary file format');
    bool identity(Object? key) =>
        key is String && key.lastIndexOf('@') > 0 && !key.endsWith('@');
    bool terms(Object? value) =>
        value is Map &&
        value.length <= maxEntries &&
        value.entries.every(
          (entry) => entry.key is String && entry.value is String,
        );
    bool blocked(Object? value) =>
        value is List && value.every((term) => term is String);
    for (final key in keys) {
      if (data.containsKey(key) && data[key] is! Map) invalid();
    }
    final flat = data[termsKey];
    if (flat is Map &&
        flat.entries.any(
          (entry) => !identity(entry.key) || !terms(entry.value),
        )) {
      invalid();
    }
    final exclusions = data[blockedKey];
    if (exclusions is Map &&
        exclusions.entries.any(
          (entry) => !identity(entry.key) || !blocked(entry.value),
        )) {
      invalid();
    }
    final groups = data[groupsKey];
    final linked = <String>{};
    if (groups is Map) {
      for (final entry in groups.entries) {
        final group = entry.value;
        if (entry.key is! String ||
            group is! Map ||
            !terms(group['terms']) ||
            !blocked(group['blocked']) ||
            group['members'] is! List) {
          invalid();
        }
        final members = group['members'] as List;
        if (members.length < 2 ||
            !members.every(identity) ||
            members.toSet().length != members.length ||
            members.any(linked.contains)) {
          invalid();
        }
        for (final language in ['sourceLang', 'targetLang']) {
          if (group.containsKey(language) &&
              (group[language] is! String ||
                  (group[language] as String).isEmpty)) {
            invalid();
          }
        }
        linked.addAll(members.cast<String>());
      }
    }
  }

  ComicGlossaries.fromData(Map data) {
    final terms = data[termsKey];
    final blocked = data[blockedKey];
    if (terms is Map) {
      for (final entry in terms.entries) {
        if (entry.key is String && entry.value is Map) {
          _comics[entry.key] = _Glossary(_readTerms(entry.value), {});
        }
      }
    }
    if (blocked is Map) {
      for (final entry in blocked.entries) {
        if (entry.key is! String || entry.value is! List) continue;
        _table(entry.key).blocked.addAll(_readBlocked(entry.value));
      }
    }
    final groups = data[groupsKey];
    final linked = <String>{};
    if (groups is Map) {
      for (final entry in groups.entries) {
        final group = entry.value;
        if (entry.key is! String ||
            group is! Map ||
            group['terms'] is! Map ||
            group['members'] is! List ||
            group['blocked'] is! List) {
          continue;
        }
        final members = (group['members'] as List).whereType<String>().toSet();
        if (members.length < 2 ||
            members.any(
              (key) =>
                  key.lastIndexOf('@') < 1 ||
                  key.endsWith('@') ||
                  linked.contains(key),
            )) {
          continue;
        }
        final table = _Glossary(
          _readTerms(group['terms']),
          _readBlocked(group['blocked']),
          id: entry.key,
          sourceLang: group['sourceLang'] is String
              ? group['sourceLang']
              : null,
          targetLang: group['targetLang'] is String
              ? group['targetLang']
              : null,
        );
        table.blocked.removeAll(table.terms.keys);
        for (final member in members) {
          _comics[member] = table;
        }
        linked.addAll(members);
      }
    }
  }

  static bool validTerm(String source, String translation) =>
      !RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch('$source$translation') &&
      LlmTranslator.isValidGlossaryTerm(source, translation);

  static Map<String, String> _readTerms(Object? value) {
    final result = <String, String>{};
    if (value is! Map) return result;
    for (final entry in value.entries) {
      if (entry.key is! String || entry.value is! String) continue;
      final source = (entry.key as String).trim();
      final translation = (entry.value as String).trim();
      if (validTerm(source, translation)) result[source] = translation;
    }
    while (result.length > maxEntries) {
      result.remove(result.keys.first);
    }
    return result;
  }

  static Set<String> _readBlocked(Object? value) => value is List
      ? value.whereType<String>().where((term) => validTerm(term, term)).toSet()
      : {};

  _Glossary _table(String comic) =>
      _comics.putIfAbsent(comic, () => _Glossary({}, {}));

  Set<String> get comicKeys => _comics.keys.toSet();
  Map<String, String> termsFor(String comic) =>
      Map.unmodifiable(_comics[comic]?.terms ?? {});
  Set<String> blockedFor(String comic) =>
      Set.unmodifiable(_comics[comic]?.blocked ?? {});

  ({String? source, String? target}) languagesFor(String comic) =>
      (source: _comics[comic]?.sourceLang, target: _comics[comic]?.targetLang);

  bool bindLanguages(String comic, String source, String target) {
    final table = _table(comic);
    var changed = false;
    if ((table.sourceLang == null || table.sourceLang == 'auto') &&
        source != 'auto') {
      table.sourceLang = source;
      changed = true;
    }
    if (table.targetLang == null) {
      table.targetLang = target;
      changed = true;
    }
    return changed;
  }

  Set<String> membersOf(String comic) {
    final table = _comics[comic];
    if (table == null) return {comic};
    return _comics.keys.where((key) => identical(_comics[key], table)).toSet();
  }

  static Map<String, String> combined(
    Map<String, String> current,
    Map<String, String> incoming, {
    required bool replace,
    required bool preferImported,
  }) => replace
      ? Map.of(incoming)
      : preferImported
      ? {...current, ...incoming}
      : {...incoming, ...current};

  void importTerms(
    String comic,
    Map<String, String> incoming, {
    required bool replace,
    required bool preferImported,
    String? shareWith,
    bool independent = true,
    String? sourceLang,
    String? targetLang,
  }) {
    if (shareWith == comic) {
      throw const FormatException('Choose another glossary');
    }
    if (shareWith != null) incoming = termsFor(shareWith);
    if (incoming.isEmpty ||
        incoming.entries.any((e) => !validTerm(e.key, e.value))) {
      throw const FormatException('No valid glossary terms to import');
    }
    final merged = combined(
      termsFor(comic),
      incoming,
      replace: replace,
      preferImported: preferImported,
    );
    if (merged.length > maxEntries) {
      throw const FormatException(
        'The resulting glossary exceeds 10,000 terms',
      );
    }
    if (shareWith != null) {
      final source = _table(shareWith);
      final blocked = {...source.blocked, ...blockedFor(comic)}
        ..removeAll(merged.keys);
      source.terms
        ..clear()
        ..addAll(merged);
      source.blocked
        ..clear()
        ..addAll(blocked);
      source.id ??= const Uuid().v4();
      _comics[comic] = source;
    } else {
      final table = independent ? _table(comic).copy() : _table(comic);
      table.terms
        ..clear()
        ..addAll(merged);
      table.blocked.removeAll(merged.keys);
      _comics[comic] = table;
    }
    if ((!independent || shareWith != null) &&
        sourceLang != null &&
        targetLang != null) {
      bindLanguages(comic, sourceLang, targetLang);
    }
  }

  void detach(String comic) => _comics[comic] = _table(comic).copy();

  bool setTerm(String comic, String source, String translation) {
    source = source.trim();
    translation = translation.trim();
    if (!validTerm(source, translation)) return false;
    final table = _table(comic);
    if (!table.terms.containsKey(source) && table.terms.length >= maxEntries) {
      return false;
    }
    table.terms[source] = translation;
    table.blocked.remove(source);
    return true;
  }

  void removeTerm(String comic, String source, {bool block = false}) {
    final table = _table(comic);
    table.terms.remove(source);
    if (block) table.blocked.add(source);
  }

  void unblock(String comic, String source) =>
      _table(comic).blocked.remove(source);
  void clear(String comic) => _table(comic).terms.clear();

  bool learn(String comic, Map<String, String> discovered) {
    if (discovered.isEmpty) return false;
    final table = _table(comic);
    var changed = false;
    for (final entry in discovered.entries) {
      if (table.terms.length >= maxEntries) break;
      if (table.terms.containsKey(entry.key) ||
          table.blocked.contains(entry.key) ||
          !validTerm(entry.key, entry.value)) {
        continue;
      }
      table.terms[entry.key] = entry.value;
      changed = true;
    }
    return changed;
  }

  Map<String, dynamic> toData() {
    final groups = <String, dynamic>{};
    for (final table in _comics.values.toSet()) {
      final members = _comics.keys
          .where((key) => identical(_comics[key], table))
          .toList();
      if (members.length < 2) continue;
      final id = table.id ??= const Uuid().v4();
      groups[id] = {
        'members': members,
        'terms': Map.of(table.terms),
        'blocked': table.blocked.toList(),
        if (table.sourceLang != null) 'sourceLang': table.sourceLang,
        if (table.targetLang != null) 'targetLang': table.targetLang,
      };
    }
    // Flat snapshots keep older backups and apps usable without shared support.
    return {
      termsKey: {
        for (final entry in _comics.entries)
          entry.key: Map.of(entry.value.terms),
      },
      blockedKey: {
        for (final entry in _comics.entries)
          entry.key: entry.value.blocked.toList(),
      },
      groupsKey: groups,
    };
  }

  Map<String, dynamic> forComics(Set<String> selected) {
    final copy = ComicGlossaries.fromData(toData());
    copy._comics.removeWhere((key, _) => !selected.contains(key));
    return copy.toData();
  }

  /// Translation-only imports never change an existing comic's table or links.
  static Map<String, dynamic> mergePreferences(
    Map local,
    Map incoming, {
    required bool replace,
  }) {
    final imported = ComicGlossaries.fromData(incoming);
    if (replace) return imported.toData();
    final result = ComicGlossaries.fromData(local);
    final existing = result.comicKeys;
    final copies = <_Glossary, _Glossary>{};
    for (final entry in imported._comics.entries) {
      if (existing.contains(entry.key)) continue;
      final original = entry.value;
      final copy = copies.putIfAbsent(original, () {
        if (original.id != null) {
          for (final table in result._comics.values) {
            if (table.id == original.id) return table;
          }
        }
        return original.copy()
          ..id = original.id
          ..sourceLang = original.sourceLang
          ..targetLang = original.targetLang;
      });
      result._comics[entry.key] = copy;
    }
    return result.toData();
  }
}
