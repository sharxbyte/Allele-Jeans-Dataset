import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

/// Sends an exported participant folder to Allele's Google Drive through the
/// intake script (server/apps_script). The endpoint and key are supplied at
/// build time:  --dart-define=ALLELE_UPLOAD_URL=...  --dart-define=ALLELE_UPLOAD_KEY=...
/// Without a URL, automatic upload is off and participants share the .zip.
class CollectUploader {
  static const String endpoint = String.fromEnvironment('ALLELE_UPLOAD_URL');
  static const String key = String.fromEnvironment('ALLELE_UPLOAD_KEY');
  static bool get configured => endpoint.isNotEmpty;

  /// Chunk size for resumable uploads; Google requires multiples of 256 KiB.
  static const int chunkBytes = 32 * 256 * 1024; // 8 MiB

  /// Local bookkeeping files that are never uploaded.
  static const _local = {'upload_state.json', 'summary.json'};

  final String _endpoint;
  final String _key;
  final HttpClient _http;
  CollectUploader({String? endpointOverride, String? keyOverride, HttpClient? client})
      : _endpoint = endpointOverride ?? endpoint,
        _key = keyOverride ?? key,
        _http = client ?? (HttpClient()..connectionTimeout = const Duration(seconds: 30));

  /// Files to send, in upload order (small first, video last), relative to [dir].
  static List<String> filesOf(Directory dir) {
    final out = <String>[];
    for (final e in dir.listSync(recursive: true)) {
      if (e is! File) continue;
      final rel = e.path.substring(dir.path.length + 1).replaceAll('\\', '/');
      if (_local.contains(rel)) continue;
      out.add(rel);
    }
    int rank(String p) => p == 'turn.mp4' ? 3 : (p.endsWith('.jpg') ? 2 : (p.endsWith('.png') ? 1 : 0));
    out.sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : a.compareTo(b));
    return out;
  }

  /// Total bytes that [uploadFolder] would send (for the data-use notice).
  static int bytesToSend(Directory dir) {
    final done = _readState(dir).done;
    int n = 0;
    for (final rel in filesOf(dir)) {
      if (!done.contains(rel)) n += File('${dir.path}/$rel').lengthSync();
    }
    return n;
  }

  static bool isFinished(Directory dir) => _readState(dir).finalized;

  /// Uploads every file not yet sent, then registers the participant's labels.
  /// [onProgress] gets (bytes sent so far, bytes total, current file).
  Future<List<String>> uploadFolder(Directory dir, {void Function(int sent, int total, String file)? onProgress}) async {
    final segs = dir.uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final sid = segs.last, pid = segs[segs.length - 2];
    if (!File('${dir.path}/consent/training_consent.json').existsSync()) {
      throw const UploadException('No signed training consent: this submission is not uploaded.');
    }
    final state = _readState(dir);
    final files = filesOf(dir);
    final total = files.fold<int>(0, (s, rel) => s + File('${dir.path}/$rel').lengthSync());
    int sent = files.where(state.done.contains).fold<int>(0, (s, rel) => s + File('${dir.path}/$rel').lengthSync());
    // Nothing starts unless the whole remaining submission fits in Allele's storage.
    if (!state.finalized) await _call({'action': 'check', 'pid': pid, 'sid': sid, 'total': total - sent});
    for (final rel in files) {
      if (state.done.contains(rel)) continue;
      final f = File('${dir.path}/$rel');
      final size = await f.length();
      final start = await _call({'action': 'start', 'pid': pid, 'sid': sid, 'path': rel, 'size': size});
      final base = sent;
      await _putResumable(start['uploadUrl'] as String, f, size, (s) => onProgress?.call(base + s, total, rel));
      sent += size;
      state.done.add(rel);
      _writeState(dir, state);
    }
    final summaryFile = File('${dir.path}/summary.json');
    final summary = summaryFile.existsSync() ? jsonDecode(summaryFile.readAsStringSync()) : <String, dynamic>{};
    final fin = await _call({'action': 'finalize', 'pid': pid, 'sid': sid, 'summary': summary});
    state.finalized = true;
    _writeState(dir, state);
    onProgress?.call(total, total, '');
    return ((fin['missing'] as List?) ?? const []).cast<String>();
  }

  /// POST to the Apps Script web app. It answers with a redirect to the
  /// result, which must be fetched with GET.
  Future<Map<String, dynamic>> _call(Map<String, dynamic> body) async {
    final payload = jsonEncode({...body, if (_key.isNotEmpty) 'key': _key});
    for (int attempt = 0;; attempt++) {
      try {
        var uri = Uri.parse(_endpoint);
        final req = await _http.postUrl(uri);
        req.followRedirects = false;
        req.headers.contentType = ContentType.json;
        req.write(payload);
        var res = await req.close();
        for (int hop = 0; res.statusCode >= 300 && res.statusCode < 400; hop++) {
          final loc = res.headers.value(HttpHeaders.locationHeader);
          await res.drain<void>();
          if (loc == null || hop > 5) throw const UploadException('Upload service redirect failed.');
          uri = uri.resolve(loc);
          final g = await _http.getUrl(uri);
          g.followRedirects = false;
          res = await g.close();
        }
        final text = await res.transform(utf8.decoder).join();
        if (res.statusCode != 200) throw UploadException('Upload service error ${res.statusCode}.');
        final j = jsonDecode(text) as Map<String, dynamic>;
        if (j['code'] == 'storage_full') throw const UploadException(UploadException.storageFull, code: 'storage_full');
        if (j['ok'] != true) throw UploadException('Upload refused: ${j['error']}');
        return j;
      } on UploadException catch (e) {
        if (e.code != null || e.message.startsWith('Upload refused') || attempt >= 3) rethrow;
      } on IOException {
        if (attempt >= 3) rethrow;
      } on FormatException {
        if (attempt >= 3) rethrow;
      }
      await Future<void>.delayed(Duration(seconds: 2 << attempt));
    }
  }

  /// Google Drive resumable upload: PUT chunks with Content-Range; 308 means
  /// "continue", 200/201 means done. On errors, ask the server how much it has.
  Future<void> _putResumable(String url, File f, int total, void Function(int sent) progress) async {
    final uri = Uri.parse(url);
    final raf = await f.open();
    int offset = 0, failures = 0;
    try {
      while (true) {
        try {
          final req = await _http.putUrl(uri);
          if (total == 0) {
            req.contentLength = 0;
          } else {
            final end = math.min(offset + chunkBytes, total);
            await raf.setPosition(offset);
            final bytes = await raf.read(end - offset);
            req.headers.set('Content-Range', 'bytes $offset-${end - 1}/$total');
            req.contentLength = bytes.length;
            req.add(bytes);
          }
          final res = await req.close();
          final range = res.headers.value('range');
          await res.drain<void>();
          if (res.statusCode == 200 || res.statusCode == 201) {
            progress(total);
            return;
          }
          if (res.statusCode == 308) {
            offset = _rangeEnd(range);
            failures = 0;
            progress(offset);
            continue;
          }
          if (res.statusCode == 404 || res.statusCode == 410) {
            throw const UploadException('Upload session expired; please retry.');
          }
          throw UploadException('Drive upload error ${res.statusCode}.');
        } on UploadException catch (e) {
          if (e.message.startsWith('Upload session expired') || ++failures > 6) rethrow;
        } on IOException {
          if (++failures > 6) rethrow;
        }
        await Future<void>.delayed(Duration(seconds: math.min(60, 2 << failures)));
        final have = await _queryOffset(uri, total);
        if (have >= total) {
          progress(total);
          return;
        }
        offset = have;
      }
    } finally {
      await raf.close();
    }
  }

  Future<int> _queryOffset(Uri uri, int total) async {
    try {
      final req = await _http.putUrl(uri);
      req.headers.set('Content-Range', 'bytes */$total');
      req.contentLength = 0;
      final res = await req.close();
      final range = res.headers.value('range');
      await res.drain<void>();
      if (res.statusCode == 200 || res.statusCode == 201) return total;
      if (res.statusCode == 308) return _rangeEnd(range);
    } on IOException {
      // fall through: restart this file's remaining bytes from what we know
    }
    return 0;
  }

  /// "bytes=0-1234" → 1235 (next byte to send); no header → 0.
  static int _rangeEnd(String? range) {
    final m = RegExp(r'bytes=\d+-(\d+)').firstMatch(range ?? '');
    return m == null ? 0 : int.parse(m.group(1)!) + 1;
  }

  static _State _readState(Directory dir) {
    final f = File('${dir.path}/upload_state.json');
    if (!f.existsSync()) return _State();
    try {
      final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      return _State()
        ..done.addAll(((j['done'] as List?) ?? const []).cast<String>())
        ..finalized = j['finalized'] == true;
    } catch (_) {
      return _State();
    }
  }

  static void _writeState(Directory dir, _State s) {
    File('${dir.path}/upload_state.json').writeAsStringSync(jsonEncode({'done': s.done.toList(), 'finalized': s.finalized}));
  }

  void close() => _http.close(force: true);
}

class _State {
  final Set<String> done = {};
  bool finalized = false;
}

class UploadException implements Exception {
  static const storageFull = "Allele's storage is full right now. Your submission is saved on this phone and will be sent "
      'later; the app offers it again each time it opens.';
  final String message;
  final String? code; // 'storage_full' when the server has no room
  const UploadException(this.message, {this.code});
  @override
  String toString() => message;
}

String formatBytes(int b) {
  if (b >= 1024 * 1024 * 1024) return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  if (b >= 1024 * 1024) return '${(b / (1024 * 1024)).toStringAsFixed(0)} MB';
  return '${(b / 1024).toStringAsFixed(0)} KB';
}
