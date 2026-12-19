/// Hides what identifies a site, an account or this device in text that is
/// about to be posted in public.
///
/// Best effort: free text, such as a title quoted inside an error message,
/// cannot be recognised. That is why the result is shown before it leaves.
class Redactor {
  /// [names] are replaced by a numbered alias and [secrets] removed, wherever
  /// they stand as a word of their own.
  Redactor({
    Iterable<String> names = const [],
    Iterable<String> secrets = const [],
  }) : _names = _wordPattern(names),
       _secrets = _wordPattern(secrets);

  static const hidden = '<hidden>';

  final RegExp? _names;

  final RegExp? _secrets;

  final _aliases = <String, String>{};

  final _sites = <String, String>{};

  /// Shorter terms are too likely to be part of ordinary text.
  static RegExp? _wordPattern(Iterable<String> terms) {
    final words =
        terms
            .map((term) => term.trim())
            .where((term) => term.length >= 3)
            .toSet()
            .toList()
          ..sort((a, b) => b.length.compareTo(a.length));
    if (words.isEmpty) return null;
    return RegExp(
      '(?<![A-Za-z0-9_])(?:${words.map(RegExp.escape).join('|')})'
      '(?![A-Za-z0-9_])',
      caseSensitive: false,
    );
  }

  /// One alias per host for the whole report, so "the same site again" still
  /// reads as such.
  String _site(String host) =>
      _sites.putIfAbsent(host.toLowerCase(), () => 'site-${_sites.length + 1}');

  // Header values contain spaces and separators, so they go to the line's end.
  static final _credentialLine = RegExp(
    r'''\b((?:proxy-)?authorization|(?:set-)?cookie2?(?: header)?)\b((?:\\*["'])?[ \t]*[:=][ \t]*)[^\n]*''',
    caseSensitive: false,
  );

  static final _bearer = RegExp(r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{8,}');

  static const _sensitiveKey =
      r'\b(token|access_token|refresh_token|id_token|api[_-]?key|x-api-key|password|passwd|pwd|secret|client_secret|signature|session_?id|sid|account|username|comic_?title|comic_?name|title)\b';

  // Escaped JSON can be nested or truncated. Do not guess the closing quote.
  static final _nestedSecret = RegExp(
    '$_sensitiveKey'
    r'''(\\+["'][ \t]*[:=][ \t]*)[^\r\n]*''',
    caseSensitive: false,
  );

  // Log limits can cut a quoted value short, even just after an escape.
  static final _secretPair = RegExp(
    '$_sensitiveKey'
    r'''(["']?[ \t]*[:=][ \t]*)'''
    r'''("(?:\\[^\r\n]|[^"\\\r\n])*["\\]?|'(?:\\[^\r\n]|[^'\\\r\n])*['\\]?|[^\s"'&;,}\]]+)''',
    caseSensitive: false,
  );

  static final _url = RegExp(
    r'''\b([a-z][a-z0-9+.-]{1,15})://[^\s"'<>]+''',
    caseSensitive: false,
  );

  static const _networkSchemes = {
    'http',
    'https',
    'ws',
    'wss',
    'ftp',
    'ftps',
    'dav',
    'davs',
    'webdav',
    'smb', //
  };

  // Anchored to the start of a run of name characters: without that, every
  // position in a long token is tried and the scan turns quadratic.
  static final _email = RegExp(
    r'(?<![\w.+-])[\w.+-]{1,64}@[\w-]+(?:\.[\w-]+)+',
  );

  // The last label must end the name, or `java.net.SocketException` and the
  // like would read as hosts. The list leaves out endings that double as
  // everyday member names (`padding.top`, `item.id`).
  static final _host = RegExp(
    r'(?<![\w@/.\\-])(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+'
    r'(?:com|net|org|xyz|club|vip|icu|moe|tv|io|cn|jp|kr|tw|hk|ru|de|fr|uk|eu|nl|gg|pw|cx|lol)'
    r'(?![\w-]|\.\w)',
    caseSensitive: false,
  );

  // Four dotted numbers are as often a build number (`5.0.0.102`) as an
  // address, so one counts only with a port or where a message calls it one.
  static final _ipv4 = RegExp(
    r'((?:address|host|ip)\s*[:=]\s*)?'
    r'(?<![\w.])((?:\d{1,3}\.){3}\d{1,3})(:\d{1,5})?(?![\w.])',
    caseSensitive: false,
  );

  // How dart:io reports the file an operation failed on. Folder names are
  // often titles.
  static final _quotedPath = RegExp(r"(path\s*=\s*')([^']*)'");

  static final _homeDirectory = RegExp(
    r'''((?:[A-Za-z]:[\\/]+Users[\\/]+)|(?:/Users/)|(?:/home/))[^\\/\r\n"']+''',
    caseSensitive: false,
  );

  static final _extension = RegExp(r'\.[A-Za-z0-9]{1,5}$');

  String redact(String text) {
    final secrets = _secrets;
    if (secrets != null) text = text.replaceAll(secrets, hidden);
    final names = _names;
    if (names != null) {
      text = text.replaceAllMapped(
        names,
        (m) => _aliases.putIfAbsent(
          m[0]!.toLowerCase(),
          () => 'script-${_aliases.length + 1}',
        ),
      );
    }
    return text
        .replaceAllMapped(_nestedSecret, (m) => '${m[1]}${m[2]}$hidden')
        .replaceAllMapped(_credentialLine, (m) => '${m[1]}${m[2]}$hidden')
        .replaceAllMapped(_bearer, (m) => '${m[1]} $hidden')
        .replaceAllMapped(_url, _replaceUrl)
        .replaceAllMapped(_secretPair, (m) {
          final value = m[3]!;
          final quote = value.startsWith('"') || value.startsWith("'")
              ? value[0]
              : '';
          return '${m[1]}${m[2]}$quote$hidden$quote';
        })
        .replaceAll(_email, '<email>')
        .replaceAllMapped(_quotedPath, (m) {
          final extension = _extension.firstMatch(m[2]!)?[0] ?? '';
          return "${m[1]}<path>$extension'";
        })
        .replaceAllMapped(_homeDirectory, (m) => '${m[1]}<user>')
        .replaceAllMapped(_host, (m) => _site(m[0]!))
        .replaceAllMapped(_ipv4, (m) {
          if (m[1] == null && m[3] == null) return m[0]!;
          return '${m[1] ?? ''}${_site(m[2]!)}';
        });
  }

  String _replaceUrl(Match match) {
    final scheme = match[1]!.toLowerCase();
    final raw = match[0]!;
    if (scheme == 'content') return 'content://<uri>';
    if (!_networkSchemes.contains(scheme)) return raw;
    // Punctuation that follows a URL in prose is not part of it.
    var end = raw.length;
    while (end > 0 && '.,;:!?)]}'.contains(raw[end - 1])) {
      end--;
    }
    final rest = raw.substring(scheme.length + 3, end);
    final pathStart = rest.indexOf(RegExp(r'[/?#]'));
    var authority = pathStart == -1 ? rest : rest.substring(0, pathStart);
    final path = pathStart == -1
        ? ''
        : rest.substring(pathStart).split(RegExp(r'[?#]')).first;
    authority = authority.substring(authority.lastIndexOf('@') + 1);
    final port = authority.lastIndexOf(':');
    if (port != -1 && !authority.endsWith(']')) {
      authority = authority.substring(0, port);
    }
    // The path and query can name the site or carry a token; the extension is
    // kept because the kind of file is often what matters.
    final shown = path.length <= 1
        ? ''
        : '/…${_extension.firstMatch(path)?[0] ?? ''}';
    return '$scheme://${_site(authority)}$shown${raw.substring(end)}';
  }
}
