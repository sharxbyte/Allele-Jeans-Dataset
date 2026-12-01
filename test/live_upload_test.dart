import 'dart:io';
import 'dart:typed_data';

import 'package:allele_collect/src/features/collect/collect_upload.dart';
import 'package:flutter_test/flutter_test.dart';

/// Live check against the real Apps Script intake (not run by default).
///   ALLELE_LIVE_URL=https://script.google.com/macros/s/…/exec ALLELE_LIVE_KEY=… flutter test test/live_upload_test.dart
/// Uploads a tiny synthetic submission for participant P000000 (a test ID real
/// participants never get); delete "dataset/subjects/P000000" and
/// "private/*/P000000*" in Drive afterwards.
void main() {
  final url = Platform.environment['ALLELE_LIVE_URL'];
  final key = Platform.environment['ALLELE_LIVE_KEY'] ?? '';

  test('live upload of a synthetic submission', () async {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final sid = 'S${now.year}${two(now.month)}${two(now.day)}T${two(now.hour)}${two(now.minute)}${two(now.second)}-0000';
    final tmp = await Directory.systemTemp.createTemp('live');
    final dir = Directory('${tmp.path}/P000000/$sid')..createSync(recursive: true);
    Directory('${dir.path}/consent').createSync();
    File('${dir.path}/meta.json').writeAsStringSync('{"participant_id":"P000000","submission_id":"$sid","note":"live upload test"}');
    File('${dir.path}/measurements.csv').writeAsStringSync('number,id,label,tape_height_cm,relaxed_cm,snug_cm,note\n');
    File('${dir.path}/capture.json').writeAsStringSync('{}');
    File('${dir.path}/front.jpg').writeAsBytesSync(Uint8List(4096));
    File('${dir.path}/side.jpg').writeAsBytesSync(Uint8List(4096));
    // Larger than one chunk, so the multi-chunk resumable path is exercised.
    File('${dir.path}/turn.mp4').writeAsBytesSync(Uint8List(CollectUploader.chunkBytes + 1234));
    File('${dir.path}/consent/training_consent.json').writeAsStringSync('{"document":"training_consent","test":true}');
    File('${dir.path}/summary.json').writeAsStringSync('{"submission_id":"$sid","clothing":"test","height_cm":170.0}');

    final up = CollectUploader(endpointOverride: url, keyOverride: key);
    final missing = await up.uploadFolder(dir, onProgress: (s, t, f) {});
    up.close();
    // ignore: avoid_print
    print('uploaded P000000/$sid, missing: $missing');
    expect(missing, isEmpty);
    expect(CollectUploader.isFinished(dir), isTrue);
  }, skip: url == null ? 'ALLELE_LIVE_URL not set' : null, timeout: const Timeout(Duration(minutes: 5)));
}
