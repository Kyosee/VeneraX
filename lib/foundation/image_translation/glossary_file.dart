import 'dart:convert';

import 'llm_translator.dart';

class GlossaryFileData {
  GlossaryFileData({
    required Map<String, String> terms,
    required List<MapEntry<String, String>> invalidEntries,
    this.sourceLang,
    this.targetLang,
  }) : terms = Map.unmodifiable(terms),
       invalidEntries = List.unmodifiable(invalidEntries);

  final Map<String, String> terms;
  final List<MapEntry<String, String>> invalidEntries;
  final String? sourceLang;
  final String? targetLang;
}

class GlossaryFile {
  static const extensions = ['json', 'csv', 'tsv', 'txt'];
  static const maxBytes = 2 * 1024 * 1024;
  static final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');

  static GlossaryFileData decode(List<int> bytes, String extension) {
    final format = _format(extension);
    if (bytes.length > maxBytes) {
      throw const FormatException('Glossary file is too large');
    }
    String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw const FormatException('Glossary file must use UTF-8');
    }
    if (text.startsWith('\ufeff')) text = text.substring(1);
    switch (format) {
      case 'json':
        return _json(text);
      case 'csv':
      case 'tsv':
        final rows = _table(text, format == 'csv' ? ',' : '\t');
        if (rows.isEmpty ||
            rows.first.length != 2 ||
            rows.first[0].trim().toLowerCase() != 'source' ||
            rows.first[1].trim().toLowerCase() != 'translation') {
          throw const FormatException('Invalid glossary file format');
        }
        return _entries(_twoColumns(rows.skip(1)));
      default:
        final rows = const LineSplitter().convert(text);
        return _entries([
          for (final line in rows)
            if (line.trim().isNotEmpty) _textEntry(line),
        ]);
    }
  }

  static String encode(
    Map<String, String> terms,
    String extension, {
    String? sourceLang,
    String? targetLang,
  }) {
    final format = _format(extension);
    if (format == 'json') {
      return '${const JsonEncoder.withIndent('  ').convert({'version': 1, if (sourceLang != null) 'sourceLang': sourceLang, if (targetLang != null) 'targetLang': targetLang, 'terms': terms})}\n';
    }
    if (format == 'txt') {
      return terms.entries
          .map((entry) => '${entry.key}\t${entry.value}\n')
          .join();
    }
    final separator = format == 'csv' ? ',' : '\t';
    String quote(String value) =>
        value.contains(separator) || value.contains(RegExp('["\r\n]'))
        ? '"${value.replaceAll('"', '""')}"'
        : value;
    final rows = [
      'source${separator}translation',
      for (final entry in terms.entries)
        '${quote(entry.key)}$separator${quote(entry.value)}',
    ];
    return '${rows.join('\n')}\n';
  }

  static String _format(String extension) {
    final format = extension.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    if (!extensions.contains(format)) {
      throw const FormatException('Unsupported glossary file format');
    }
    return format;
  }

  static GlossaryFileData _json(String text) {
    dynamic value;
    try {
      value = jsonDecode(text);
    } on FormatException {
      throw const FormatException('Invalid glossary file format');
    }
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid glossary file format');
    }
    final members = _jsonMembers(text.trim());
    if (value.values.every((value) => value is String)) {
      return _entries(_jsonEntries(members));
    }
    const allowed = {'version', 'sourceLang', 'targetLang', 'terms'};
    if (value.keys.any((key) => !allowed.contains(key)) ||
        value['version'] is! int ||
        value['version'] != 1 ||
        value['terms'] is! Map<String, dynamic> ||
        members.map((member) => member.key).toSet().length != members.length) {
      throw const FormatException('Invalid glossary file format');
    }
    for (final key in ['sourceLang', 'targetLang']) {
      if (value.containsKey(key) &&
          (value[key] is! String || (value[key] as String).trim().isEmpty)) {
        throw const FormatException('Invalid glossary file format');
      }
    }
    final terms = value['terms'] as Map<String, dynamic>;
    if (terms.values.any((value) => value is! String)) {
      throw const FormatException('Invalid glossary file format');
    }
    return _entries(
      _jsonEntries(
        _jsonMembers(
          members.firstWhere((member) => member.key == 'terms').value,
        ),
      ),
      sourceLang: (value['sourceLang'] as String?)?.trim(),
      targetLang: (value['targetLang'] as String?)?.trim(),
    );
  }

  static Iterable<MapEntry<String, String>> _jsonEntries(
    Iterable<MapEntry<String, String>> members,
  ) sync* {
    for (final member in members) {
      final value = jsonDecode(member.value);
      if (value is! String) {
        throw const FormatException('Invalid glossary file format');
      }
      yield MapEntry(member.key, value);
    }
  }

  // JSON decoding validates syntax; retain member slices to detect duplicate keys.
  static List<MapEntry<String, String>> _jsonMembers(String text) {
    final members = <MapEntry<String, String>>[];
    var position = 1;
    void whitespace() {
      while (position < text.length && text[position].trim().isEmpty) {
        position++;
      }
    }

    void string() {
      position++;
      while (text[position] != '"') {
        position += text[position] == r'\' ? 2 : 1;
      }
      position++;
    }

    while (true) {
      whitespace();
      if (text[position] == '}') return members;
      final keyStart = position;
      string();
      final key = jsonDecode(text.substring(keyStart, position)) as String;
      whitespace();
      position++;
      whitespace();
      final valueStart = position;
      var depth = 0;
      while (position < text.length) {
        final char = text[position];
        if (char == '"') {
          string();
          continue;
        }
        if ((char == ',' || char == '}') && depth == 0) break;
        if (char == '{' || char == '[') depth++;
        if (char == '}' || char == ']') depth--;
        position++;
      }
      members.add(MapEntry(key, text.substring(valueStart, position).trim()));
      if (text[position] == '}') return members;
      position++;
    }
  }

  static GlossaryFileData _entries(
    Iterable<MapEntry<String, String>> entries, {
    String? sourceLang,
    String? targetLang,
  }) {
    final terms = <String, String>{};
    final seen = <String, String>{};
    final invalid = <String, String>{};
    for (final entry in entries) {
      final source = entry.key.trim();
      final translation = entry.value.trim();
      if (seen.containsKey(source)) {
        if (seen[source] != translation) {
          throw const FormatException(
            'Glossary file has conflicting duplicate terms',
          );
        }
        if (terms.containsKey(source)) continue;
      }
      seen[source] = translation;
      if (_controls.hasMatch(entry.key) ||
          _controls.hasMatch(entry.value) ||
          !LlmTranslator.isValidGlossaryTerm(source, translation)) {
        invalid[source] = translation;
      } else {
        terms[source] = translation;
      }
    }
    return GlossaryFileData(
      terms: terms,
      invalidEntries: invalid.entries.toList(),
      sourceLang: sourceLang,
      targetLang: targetLang,
    );
  }

  static MapEntry<String, String> _textEntry(String line) {
    if (line.contains('\t')) {
      final columns = line.split('\t');
      if (columns.length != 2) {
        throw const FormatException('Invalid glossary file format');
      }
      return MapEntry(columns[0], columns[1]);
    }
    final separator = line.indexOf('=');
    if (separator < 0) {
      throw const FormatException('Invalid glossary file format');
    }
    return MapEntry(
      line.substring(0, separator),
      line.substring(separator + 1),
    );
  }

  static Iterable<MapEntry<String, String>> _twoColumns(
    Iterable<List<String>> rows,
  ) sync* {
    for (final row in rows) {
      if (row.length != 2) {
        throw const FormatException('Invalid glossary file format');
      }
      yield MapEntry(row[0], row[1]);
    }
  }

  static List<List<String>> _table(String text, String separator) {
    final rows = <List<String>>[];
    var row = <String>[];
    var field = StringBuffer();
    var quoted = false;
    var closedQuote = false;
    var rowHasContent = false;

    void finishField() {
      row.add(field.toString());
      field = StringBuffer();
      closedQuote = false;
    }

    void finishRow() {
      finishField();
      if (rowHasContent || row.length > 1) rows.add(row);
      row = [];
      rowHasContent = false;
    }

    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (quoted) {
        if (char == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            quoted = false;
            closedQuote = true;
          }
        } else {
          field.write(char);
        }
      } else if (char == separator) {
        rowHasContent = true;
        finishField();
      } else if (char == '\r' || char == '\n') {
        finishRow();
        if (char == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      } else if (closedQuote || (char == '"' && field.isNotEmpty)) {
        throw const FormatException('Invalid glossary file format');
      } else if (char == '"') {
        quoted = true;
        rowHasContent = true;
      } else {
        field.write(char);
        if (char.trim().isNotEmpty) rowHasContent = true;
      }
    }
    if (quoted) throw const FormatException('Invalid glossary file format');
    finishRow();
    return rows;
  }
}
