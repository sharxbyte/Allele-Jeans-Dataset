import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';

import 'collect_upload.dart';

enum _Phase { checking, askCellular, waitingNetwork, uploading, done, failed }

/// Uploads one or more exported participant folders to Allele, telling the
/// participant how much data will be sent and asking before using mobile data.
class UploadPanel extends StatefulWidget {
  final List<Directory> folders;
  final VoidCallback? onFinished;
  const UploadPanel({super.key, required this.folders, this.onFinished});

  @override
  State<UploadPanel> createState() => _UploadPanelState();
}

class _UploadPanelState extends State<UploadPanel> {
  _Phase _phase = _Phase.checking;
  int _bytes = 0, _sent = 0, _total = 0;
  String _error = '';
  List<String> _missing = const [];
  StreamSubscription<List<ConnectivityResult>>? _net;
  bool _cellularApproved = false;

  @override
  void initState() {
    super.initState();
    _bytes = widget.folders.fold(0, (s, d) => s + CollectUploader.bytesToSend(d));
    _check();
  }

  @override
  void dispose() {
    _net?.cancel();
    super.dispose();
  }

  static bool _unmetered(List<ConnectivityResult> r) => r.contains(ConnectivityResult.wifi) || r.contains(ConnectivityResult.ethernet);
  static bool _offline(List<ConnectivityResult> r) => r.isEmpty || r.every((c) => c == ConnectivityResult.none);

  Future<void> _check() async {
    final r = await Connectivity().checkConnectivity();
    if (!mounted) return;
    if (_offline(r)) return _waitFor(anyNetwork: true);
    if (_unmetered(r) || _cellularApproved) return _upload();
    setState(() => _phase = _Phase.askCellular);
  }

  void _waitFor({required bool anyNetwork}) {
    setState(() => _phase = _Phase.waitingNetwork);
    _net?.cancel();
    _net = Connectivity().onConnectivityChanged.listen((r) {
      if (_offline(r)) return;
      if (_unmetered(r) || (anyNetwork && _cellularApproved)) {
        _net?.cancel();
        _upload();
      } else if (anyNetwork) {
        _net?.cancel();
        setState(() => _phase = _Phase.askCellular);
      }
    });
  }

  Future<void> _upload() async {
    setState(() {
      _phase = _Phase.uploading;
      _sent = 0;
      _total = _bytes;
    });
    final up = CollectUploader();
    try {
      final missing = <String>[];
      int doneBytes = 0;
      for (final d in widget.folders) {
        final before = CollectUploader.bytesToSend(d);
        missing.addAll(await up.uploadFolder(d, onProgress: (s, t, _) {
          if (mounted) setState(() => _sent = doneBytes + (s - (t - before)).clamp(0, before));
        }));
        doneBytes += before;
      }
      if (!mounted) return;
      setState(() {
        _missing = missing;
        _phase = _Phase.done;
      });
      widget.onFinished?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _phase = _Phase.failed;
      });
    } finally {
      up.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = formatBytes(_bytes);
    final t = Theme.of(context).textTheme;
    Widget body;
    switch (_phase) {
      case _Phase.checking:
        body = const LinearProgressIndicator();
      case _Phase.askCellular:
        body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('You are on mobile data.', style: t.titleSmall),
          Text('Sending your submission uses about $size of data from this phone. If your data plan is limited, connect to Wi-Fi first.'),
          const SizedBox(height: 8),
          FilledButton(
              onPressed: () {
                _cellularApproved = true;
                _upload();
              },
              child: Text('Upload now over mobile data ($size)')),
          OutlinedButton(onPressed: () => _waitFor(anyNetwork: false), child: const Text('Wait for Wi-Fi')),
        ]);
      case _Phase.waitingNetwork:
        body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Waiting for ${_cellularApproved ? 'a connection' : 'Wi-Fi'}…', style: t.titleSmall),
          Text('About $size will be sent. Keep the app open; if you close it, the upload resumes next time you open the app.'),
          TextButton(onPressed: _check, child: const Text('Check again')),
        ]);
      case _Phase.uploading:
        body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Sending to Allele… ${formatBytes(_sent)} of ${formatBytes(_total)}', style: t.titleSmall),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: _total == 0 ? null : _sent / _total),
          const SizedBox(height: 4),
          const Text('Keep the app open until this finishes.'),
        ]);
      case _Phase.done:
        body = Row(children: [
          const Icon(Icons.cloud_done, color: Colors.green),
          const SizedBox(width: 8),
          Expanded(
              child: Text(_missing.isEmpty
                  ? 'Sent to Allele. Thank you!'
                  : 'Sent, but these files were missing: ${_missing.join(', ')}. You can also share the .zip.')),
        ]);
      case _Phase.failed:
        body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_error == UploadException.storageFull ? 'Waiting for space at Allele' : 'Upload did not finish', style: t.titleSmall),
          Text('$_error\nYour files are safe on this phone. Retry now, or the app will offer again next time it opens.'),
          FilledButton(onPressed: _check, child: const Text('Retry upload')),
        ]);
    }
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: body));
  }
}
