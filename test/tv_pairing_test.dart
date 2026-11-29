import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:pointycastle/export.dart'
    show AEADParameters, AESEngine, GCMBlockCipher, KeyParameter;

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/utils/sync_config_transfer.dart';
import 'package:venera/utils/tv_pairing.dart';

void main() {
  test('existing sync codes and TV codes have independent routes', () {
    final privateCode = Uri(
      scheme: 'venera',
      host: 'tv',
      path: '/1',
      queryParameters: {'ip': '192.168.1.10', 'port': '34000'},
      fragment: base64Url.encode(List.filled(32, 7)),
    );
    expect(TvPairingCode.parse(privateCode.toString())?.qr, privateCode);
    final browser = TvPairingCode.parse(privateCode.toString())!.browserQr;
    expect(TvPairingCode.parse(browser.toString())?.qr, privateCode);
    expect(
      TvPairingCode.parse(browser.replace(host: 'example.invalid').toString()),
      isNull,
    );
    expect(isSyncConfigUri(privateCode.toString()), isFalse);
    expect(TvPairingCode.parse('venera://sync?v=1&d=sample'), isNull);
  });

  test('reject, retry, confirm selected fields and retire the code', () async {
    const settings = {
      'readerMode': 'galleryRightToLeft',
      'autoPageTurningInterval': 4,
    };
    var accept = false;
    var attempts = 0;
    final ended = Completer<bool>();
    final session = await TvPairingSession.start(
      (data) async {
        expect(data, settings);
        attempts++;
        return accept;
      },
      ended.complete,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    addTearDown(session.close);
    expect(await session.code.send(settings), isFalse);
    accept = true;
    expect(await session.code.send(settings), isTrue);
    expect(await ended.future, isTrue);
    expect(session.active, isFalse);
    await expectLater(session.code.send(settings), throwsA(isA<IOException>()));
    expect(attempts, 2);
  });

  test('expiration and explicit revocation close the listener', () async {
    final ended = Completer<bool>();
    final session = await TvPairingSession.start(
      (_) async => fail('expired'),
      ended.complete,
      bindAddress: InternetAddress.loopbackIPv4,
      lifetime: const Duration(milliseconds: 40),
    );
    expect(await ended.future, isFalse);
    await expectLater(session.code.send({}), throwsA(isA<IOException>()));
    final revoked = await TvPairingSession.start(
      (_) async => fail('revoked'),
      (_) => fail('manual close'),
      bindAddress: InternetAddress.loopbackIPv4,
    );
    revoked.close();
    await expectLater(revoked.code.send({}), throwsA(isA<IOException>()));
  });

  test(
    'browser WebCrypto messages and Dart TV receipts interoperate',
    () async {
      final session = await TvPairingSession.start(
        (data) async {
          expect(data, {
            'readerMode': 'galleryRightToLeft',
            'autoPageTurningInterval': 7,
          });
          return true;
        },
        (_) {},
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(session.close);
      final process = await Process.start('node', [
        'tool/tv-companion/interop.mjs',
      ]);
      process.stdin.write(
        jsonEncode({
          'code': session.code.qr.toString(),
          'port': session.code.port,
        }),
      );
      await process.stdin.close();
      final output = process.stdout.transform(utf8.decoder).join();
      final errors = process.stderr.transform(utf8.decoder).join();
      expect(await process.exitCode, 0, reason: await errors);
      expect(jsonDecode(await output), {'accepted': true});
      expect(session.active, isFalse);
    },
  );

  test('an unauthenticated slow body does not block the paired phone', () async {
    final session = await TvPairingSession.start(
      (_) async => false,
      (_) {},
      bindAddress: InternetAddress.loopbackIPv4,
    );
    addTearDown(session.close);
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      session.code.port,
    );
    socket.write(
      'POST /settings HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 100\r\n\r\nx',
    );
    await socket.flush();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      await session.code.send({'readerMode': 'galleryLeftToRight'}),
      isFalse,
    );
    socket.destroy();
  });

  test(
    'browser origin, ciphertext, replay and concurrent request checks',
    () async {
      var receives = 0;
      final decision = Completer<bool>();
      final session = await TvPairingSession.start(
        (_) async {
          receives++;
          return decision.future;
        },
        (_) {},
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(session.close);
      Future<({int statusCode, Map<String, String> headers})> request(
        String method,
        String origin, [
        List<int>? body,
      ]) async {
        final socket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          session.code.port,
        );
        socket.write(
          '$method /settings HTTP/1.1\r\nHost: 127.0.0.1:${session.code.port}\r\nOrigin: $origin\r\nContent-Type: application/octet-stream\r\nContent-Length: ${body?.length ?? 0}\r\nConnection: close\r\n\r\n',
        );
        if (body != null) socket.add(body);
        final response = await socket.fold<List<int>>(
          [],
          (bytes, chunk) => bytes..addAll(chunk),
        );
        socket.destroy();
        if (response.isEmpty) {
          return (statusCode: 0, headers: <String, String>{});
        }
        final lines = latin1
            .decode(response)
            .split('\r\n\r\n')
            .first
            .split('\r\n');
        return (
          statusCode: int.parse(lines.first.split(' ')[1]),
          headers: {
            for (final line in lines.skip(1))
              if (line.contains(':'))
                line.substring(0, line.indexOf(':')).toLowerCase(): line
                    .substring(line.indexOf(':') + 1)
                    .trim(),
          },
        );
      }

      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        session.code.port,
      );
      socket.write(
        'OPTIONS /settings HTTP/1.1\r\nHost: 127.0.0.1:${session.code.port}\r\nOrigin: $tvCompanionOrigin\r\nAccess-Control-Request-Method: POST\r\nConnection: close\r\n\r\n',
      );
      final preflight = await socket.fold<List<int>>(
        [],
        (bytes, chunk) => bytes..addAll(chunk),
      );
      socket.destroy();
      final headers = utf8.decode(preflight);
      expect(headers, contains('204 No Content'));
      expect(
        headers.toLowerCase(),
        contains('access-control-allow-origin: $tvCompanionOrigin'),
      );
      final foreign = await request('POST', 'https://example.invalid', [1]);
      expect(foreign.statusCode, 403);
      expect(foreign.headers['access-control-allow-origin'], isNull);
      final malformed = await request(
        'POST',
        tvCompanionOrigin,
        List.filled(64, 0),
      );
      expect(malformed.statusCode, 400);
      expect(receives, 0);
      final oversized = await request(
        'POST',
        tvCompanionOrigin,
        List.filled(17000, 0),
      );
      expect(oversized.statusCode, isIn([0, 400, 413]));
      final nonce = Uint8List.fromList(List.generate(12, (index) => index));
      final key = base64Url.decode(session.code.qr.fragment);
      final plain = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'id': 'abcdefghijklmnopqrstuv==',
            'settings': {'readerMode': 'galleryLeftToRight'},
          }),
        ),
      );
      final cipher =
          (GCMBlockCipher(AESEngine())..init(
                true,
                AEADParameters(
                  KeyParameter(key),
                  128,
                  nonce,
                  Uint8List.fromList(utf8.encode('settings')),
                ),
              ))
              .process(plain);
      final body = [...nonce, ...cipher];
      final pending = request('POST', tvCompanionOrigin, body);
      for (var attempts = 0; attempts < 100 && receives == 0; attempts++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(receives, 1);
      final concurrent = await request('POST', tvCompanionOrigin, body);
      expect(concurrent.statusCode, 403);
      decision.complete(false);
      expect((await pending).statusCode, 200);
      final replay = await request('POST', tvCompanionOrigin, body);
      expect(replay.statusCode, 403);
      expect(receives, 1);
    },
  );
}
