import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:allele_collect/src/features/collect/collect_upload.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fake of the Apps Script intake (POST → 302 → GET result) and of Google
/// Drive resumable uploads (308 + Range), with one injected failure.
class _FakeServer {
  late HttpServer server;
  final Map<String, BytesBuilder> stored = {}; // path -> bytes
  final Map<String, int> sizes = {};
  final List<Map<String, dynamic>> finalized = [];
  final List<String> calls = [];
  final Map<String, Map<String, dynamic>> _results = {};
  bool failOnce = true;
  int? freeBytes; // null = unlimited
  int? checkedTotal;
  int _n = 0;

  String get base => 'http://127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest r) async {
    final path = r.uri.path;
    if (r.method == 'POST' && path == '/exec') {
      final body = jsonDecode(await utf8.decoder.bind(r).join()) as Map<String, dynamic>;
      calls.add('${body['action']} ${body['path'] ?? ''}');
      expect(body['pid'], 'PABC123');
      expect(body['sid'], 'S20261130T153012-AB12');
      Map<String, dynamic> result;
      if (body['key'] != 'k123') {
        result = {'ok': false, 'error': 'unauthorised'};
      } else if (body['action'] == 'check') {
        checkedTotal = body['total'] as int;
        result = (freeBytes != null && checkedTotal! > freeBytes!)
            ? {'ok': false, 'error': 'storage_full', 'code': 'storage_full'}
            : {'ok': true, 'freeMb': null};
      } else if (body['action'] == 'start') {
        final id = 'f${_n++}';
        stored[id] = BytesBuilder();
        sizes[id] = body['size'] as int;
        stored['${body['path']}'] = stored[id]!;
        result = {'ok': true, 'uploadUrl': '$base/upload/$id'};
      } else {
        finalized.add(body);
        result = {'ok': true, 'missing': <String>[]};
      }
      final token = 'r${_n++}';
      _results[token] = result;
      r.response.statusCode = 302;
      r.response.headers.set('location', '/result?t=$token');
      await r.response.close();
      return;
    }
    if (r.method == 'GET' && path == '/result') {
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode(_results[r.uri.queryParameters['t']]));
      await r.response.close();
      return;
    }
    if (r.method == 'PUT' && path.startsWith('/upload/')) {
      final id = path.split('/').last;
      final b = stored[id]!;
      final total = sizes[id]!;
      final cr = r.headers.value('content-range') ?? '';
      final data = await r.fold<BytesBuilder>(BytesBuilder(), (a, c) => a..add(c));
      if (cr.startsWith('bytes */')) {
        // status query
      } else if (cr.isNotEmpty) {
        final m = RegExp(r'bytes (\d+)-(\d+)/(\d+)').firstMatch(cr)!;
        final start = int.parse(m.group(1)!);
        expect(start, b.length, reason: 'chunks must continue where the server is');
        if (failOnce && start > 0) {
          // Accept nothing and break the connection mid-file once.
          failOnce = false;
          await r.response.detachSocket().then((s) => s.destroy());
          return;
        }
        b.add(data.takeBytes());
      }
      if (b.length >= total) {
        r.response.statusCode = 200;
      } else {
        r.response.statusCode = 308;
        if (b.length > 0) r.response.headers.set('range', 'bytes=0-${b.length - 1}');
      }
      await r.response.close();
    }
  }
}

void main() {
  late Directory dir;
  late _FakeServer fake;
  final rnd = math.Random(1);
  Uint8List bytes(int n) => Uint8List.fromList(List.generate(n, (_) => rnd.nextInt(256)));

  setUp(() async {
    fake = _FakeServer();
    await fake.start();
    final tmp = await Directory.systemTemp.createTemp('upl');
    dir = Directory('${tmp.path}/PABC123/S20261130T153012-AB12')..createSync(recursive: true);
    Directory('${dir.path}/consent').createSync();
    Directory('${dir.path}/contact').createSync();
    File('${dir.path}/meta.json').writeAsStringSync('{"a":1}');
    File('${dir.path}/measurements.csv').writeAsStringSync('number,id\n');
    File('${dir.path}/front.jpg').writeAsBytesSync(bytes(1000));
    File('${dir.path}/turn.mp4').writeAsBytesSync(bytes(CollectUploader.chunkBytes * 2 + 12345)); // 3 chunks
    File('${dir.path}/consent/training_consent.json').writeAsStringSync('{}');
    File('${dir.path}/contact/contact.json').writeAsStringSync('{}');
    File('${dir.path}/summary.json').writeAsStringSync('{"height_cm":172.7}');
  });

  tearDown(() => fake.server.close(force: true));

  test('uploads every file (resuming after a dropped connection) and finalizes', () async {
    final up = CollectUploader(endpointOverride: '${fake.base}/exec', keyOverride: 'k123');
    final progress = <int>[];
    final missing = await up.uploadFolder(dir, onProgress: (s, t, f) => progress.add(s));
    expect(missing, isEmpty);
    // Video last, bookkeeping files never sent.
    expect(fake.calls.last, 'finalize ');
    expect(fake.calls[fake.calls.length - 2], 'start turn.mp4');
    expect(fake.calls.any((c) => c.contains('summary.json') || c.contains('upload_state')), isFalse);
    for (final rel in ['meta.json', 'front.jpg', 'turn.mp4', 'consent/training_consent.json', 'contact/contact.json']) {
      expect(fake.stored[rel]!.toBytes(), File('${dir.path}/$rel').readAsBytesSync(), reason: rel);
    }
    expect(fake.failOnce, isFalse, reason: 'the injected failure happened');
    expect(fake.finalized.single['summary'], {'height_cm': 172.7});
    expect(CollectUploader.isFinished(dir), isTrue);
    expect(progress.last, progress.reduce(math.max));
    up.close();
  });

  test('restart skips files already sent', () async {
    File('${dir.path}/upload_state.json').writeAsStringSync(jsonEncode({'done': ['meta.json', 'front.jpg'], 'finalized': false}));
    expect(CollectUploader.bytesToSend(dir), lessThan(CollectUploader.chunkBytes * 3));
    final up = CollectUploader(endpointOverride: '${fake.base}/exec', keyOverride: 'k123');
    await up.uploadFolder(dir);
    expect(fake.calls.where((c) => c == 'start meta.json' || c == 'start front.jpg'), isEmpty);
    up.close();
  });

  test('no signed consent: nothing is uploaded', () async {
    File('${dir.path}/consent/training_consent.json').deleteSync();
    final up = CollectUploader(endpointOverride: '${fake.base}/exec', keyOverride: 'k123');
    await expectLater(up.uploadFolder(dir), throwsA(isA<UploadException>()));
    expect(fake.calls, isEmpty);
    up.close();
  });

  test('wrong key is refused without retrying forever', () async {
    final up = CollectUploader(endpointOverride: '${fake.base}/exec', keyOverride: 'wrong');
    await expectLater(up.uploadFolder(dir), throwsA(isA<UploadException>()));
    expect(fake.calls.length, 1);
    up.close();
  });

  test('storage full: nothing is uploaded and the submission stays pending', () async {
    fake.freeBytes = 1024 * 1024; // 1 MB left, submission is ~16 MB
    final up = CollectUploader(endpointOverride: '${fake.base}/exec', keyOverride: 'k123');
    await expectLater(
        up.uploadFolder(dir), throwsA(isA<UploadException>().having((e) => e.code, 'code', 'storage_full')));
    expect(fake.calls, ['check ']); // no file was started
    expect(CollectUploader.isFinished(dir), isFalse);
    // Space freed: the same submission uploads in full.
    fake.freeBytes = null;
    await up.uploadFolder(dir);
    expect(CollectUploader.isFinished(dir), isTrue);
    expect(fake.checkedTotal, greaterThan(CollectUploader.chunkBytes * 2));
    up.close();
  });
}
