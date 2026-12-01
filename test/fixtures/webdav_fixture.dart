import 'dart:io';

/// A WebDAV server that only lists and stores bytes. DataSync owns both
/// archive operations.
class WebdavFixture {
  final files = <String, List<int>>{};
  final reads = <String>[];
  final writes = <String>[];

  Future<void> serve(HttpRequest request) async {
    final path = request.uri.path;
    final response = request.response;
    try {
      if (request.method == 'PUT' && path.endsWith('.venera')) {
        files[path] = await request.fold<List<int>>(
          [],
          (bytes, chunk) => bytes..addAll(chunk),
        );
        writes.add(path);
        response.statusCode = HttpStatus.created;
        return;
      }
      await request.drain<void>();
      if (request.method == 'PROPFIND' && path == '/') {
        final entries = {
          '/': null,
          for (final file in files.entries) file.key: file.value.length,
        };
        response
          ..statusCode = HttpStatus.multiStatus
          ..headers.contentType = ContentType('application', 'xml')
          ..write('<d:multistatus xmlns:d="DAV:">');
        for (final entry in entries.entries) {
          response.write(
            '<d:response><d:href>${entry.key}</d:href><d:propstat><d:prop>'
            '<d:resourcetype>${entry.value == null ? '<d:collection/>' : ''}</d:resourcetype>'
            '<d:getcontentlength>${entry.value ?? 0}</d:getcontentlength>'
            '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
          );
        }
        response.write('</d:multistatus>');
      } else if (request.method == 'GET' && files.containsKey(path)) {
        reads.add(path);
        response
          ..headers.contentType = ContentType.binary
          ..contentLength = files[path]!.length
          ..add(files[path]!);
      } else if (request.method == 'OPTIONS') {
        response.headers.set('DAV', '1');
      } else {
        response.statusCode = HttpStatus.notFound;
      }
    } finally {
      await response.close();
    }
  }
}
