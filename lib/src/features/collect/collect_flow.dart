import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hash;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../hardware/controllers/camera_capture_controller.dart';
import '../hardware/services/hardware_detection_service.dart';
import '../hardware/services/vio_motion_engine.dart';
import 'collect_capture_screen.dart';
import 'collect_export.dart';
import 'collect_models.dart';
import 'collect_upload.dart';
import 'consent_screens.dart';
import 'measurement_entry_screen.dart';
import 'people_store.dart';
import 'upload_panel.dart';

const String kCollectAppVersion = 'collect-0.2.1';

enum _Step { people, eligibility, training, datasetChoice, dataset, contact, returning, capture, measure, exporting, done }

/// Dataset-collection build. Several people can use one phone (no PIN): pick
/// or add a person, sign once, then make as many dated submissions as wanted.
/// Data is written unencrypted for sharing with Allele.
class CollectFlow extends StatefulWidget {
  const CollectFlow({super.key});

  @override
  State<CollectFlow> createState() => _CollectFlowState();
}

class _CollectFlowState extends State<CollectFlow> {
  _Step _step = _Step.people;
  PeopleStore? _store;
  Person? _person;
  bool _newPerson = false;
  late CollectRecord _record;
  CollectCapture _capture = CollectCapture();
  CameraCaptureController? _camera;
  String? _trainingText, _datasetText;
  File? _zip;
  Directory? _exportDir;
  String? _error;
  bool _adult = false, _isSelf = false, _stillAgree = false;
  List<Directory> _pending = const [];

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final a = await rootBundle.loadString('assets/legal/training_consent.md');
    final b = await rootBundle.loadString('assets/legal/dataset_trust_agreement.md');
    final store = await PeopleStore.open();
    if (!mounted) return;
    setState(() {
      _trainingText = a;
      _datasetText = b;
      _store = store;
    });
    _loadPending();
  }

  Future<void> _loadPending() async {
    if (!CollectUploader.configured) return;
    final p = await CollectExporter.pendingUploads(CollectUploader.isFinished);
    if (mounted) setState(() => _pending = p);
  }

  static String _sha(String s) => hash.sha256.convert(utf8.encode(s)).toString();

  /// True when the person signed exactly the current training consent text.
  bool _consentCurrent(Person p) => p.trainingConsent != null && p.trainingConsent!.textSha256 == _sha(_trainingText ?? '');

  void _startFor(Person p, {required bool isNew}) {
    _person = p;
    _newPerson = isNew;
    _adult = p.adultConfirmed;
    _isSelf = false;
    _stillAgree = false;
    _zip = null;
    _exportDir = null;
    _error = null;
    _capture = CollectCapture();
    _record = CollectRecord(p.personId, DateTime.now())..sequence = p.submissions.length + 1;
    _step = isNew ? _Step.eligibility : (_consentCurrent(p) ? _Step.returning : _Step.training);
  }

  /// Copies the person's agreements and contact details into the submission.
  void _bindPerson() {
    final p = _person!;
    _record
      ..adultConfirmed = p.adultConfirmed
      ..trainingConsent = p.trainingConsent
      ..datasetAgreement = p.datasetAgreement;
    _record.contact.copyFrom(p.contact);
  }

  Future<void> _savePerson() async {
    final s = _store!;
    if (!s.people.contains(_person)) s.people.add(_person!);
    await s.save();
  }

  void _goCapture() {
    _bindPerson();
    _camera?.dispose();
    _camera = CameraCaptureController(hardwareService: HardwareDetectionService(), vioEngine: VioMotionEngine());
    _step = _Step.capture;
  }

  Future<void> _export() async {
    setState(() => _step = _Step.exporting);
    try {
      _bindPerson();
      _zip = await CollectExporter.export(_record, _capture,
          consentTexts: {'training_consent': _trainingText ?? '', 'dataset_trust_agreement': _datasetText ?? ''}, appVersion: kCollectAppVersion);
      _exportDir = await CollectExporter.submissionDir(_record.participantId, _record.submissionId);
      _person!.submissions.add(SubmissionSummary.of(_record));
      await _savePerson();
      setState(() => _step = _Step.done);
    } catch (e) {
      setState(() {
        _error = 'Export failed: $e';
        _step = _Step.measure;
      });
    }
  }

  void _home() {
    // Someone who started "Add a new person" but never signed is not kept.
    _store?.people.removeWhere((x) => x.trainingConsent == null);
    _person = null;
    _step = _Step.people;
    _loadPending();
  }

  String get _title => switch (_step) {
        _Step.people => 'Allele Collect',
        _Step.eligibility => 'Before you start',
        _Step.training => 'Training Data Consent',
        _Step.datasetChoice => 'Dataset Trust (optional)',
        _Step.dataset => 'Dataset Licence & Trust',
        _Step.contact => 'Contact details',
        _Step.returning => 'Welcome back',
        _Step.capture => 'Scan',
        _Step.measure => 'Tape measurements',
        _Step.exporting => 'Saving',
        _Step.done => 'Done',
      };

  @override
  Widget build(BuildContext context) {
    final canGoHome = _step != _Step.people && _step != _Step.capture && _step != _Step.exporting;
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
        automaticallyImplyLeading: false,
        actions: [
          if (canGoHome)
            IconButton(tooltip: 'Back to people', icon: const Icon(Icons.people), onPressed: () => setState(_home)),
        ],
      ),
      body: SafeArea(child: _body()),
    );
  }

  Widget _peopleList(TextTheme t) {
    final people = [...?_store?.people]..sort((a, b) => (b.latest?.date ?? b.createdAt).compareTo(a.latest?.date ?? a.createdAt));
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Help train Allele\'s body-measuring app', style: t.headlineSmall),
      const SizedBox(height: 8),
      const Text('Each scan takes about 20 minutes: sign once, take a front photo, a side photo and a 20-second turning video '
          '(phone on a tripod), then tape measurements at the marked spots. Wear fitted underwear, tights or swimwear. '
          'Scanning the same person again on another day, or in different clothing, is very useful.'),
      if (CollectUploader.configured) ...[
        const SizedBox(height: 8),
        const Card(
          child: ListTile(
            leading: Icon(Icons.wifi),
            title: Text('Data use'),
            subtitle: Text('Each submission (usually 40–100 MB) is uploaded from this phone to Allele at the end. '
                'If your mobile data is limited, connect to Wi-Fi first. The app asks before using mobile data.'),
          ),
        ),
      ],
      if (_pending.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('${_pending.length} submission${_pending.length == 1 ? '' : 's'} not yet sent', style: t.titleSmall),
        UploadPanel(key: ValueKey(_pending.length), folders: _pending, onFinished: _loadPending),
      ],
      const SizedBox(height: 16),
      Text('Who is being scanned?', style: t.titleMedium),
      for (final p in people)
        Card(
          child: ListTile(
            leading: const Icon(Icons.person),
            title: Text(p.displayName),
            subtitle: Text('${p.personId} · ${p.submissions.length} submission${p.submissions.length == 1 ? '' : 's'}'
                '${p.latest == null ? '' : ' · last ${p.latest!.date.toLocal().toString().substring(0, 10)}'}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => setState(() => _startFor(p, isNew: false)),
          ),
        ),
      const SizedBox(height: 8),
      FilledButton.icon(
        icon: const Icon(Icons.person_add),
        label: const Text('Add a new person'),
        onPressed: _store == null || _trainingText == null ? null : () => setState(() => _startFor(_store!.add(), isNew: true)),
      ),
      const SizedBox(height: 8),
      Text('People are stored only on this phone, without a PIN. Anyone using this phone can see the names listed here.', style: t.bodySmall),
    ]);
  }

  Widget _body() {
    final t = Theme.of(context).textTheme;
    final p = _person;
    switch (_step) {
      case _Step.people:
        return _peopleList(t);
      case _Step.eligibility:
        return ListView(padding: const EdgeInsets.all(20), children: [
          CheckboxListTile(value: _adult, onChanged: (v) => setState(() => _adult = v ?? false), title: const Text('I am 18 or older.')),
          CheckboxListTile(
              value: _isSelf,
              onChanged: (v) => setState(() => _isSelf = v ?? false),
              title: const Text('I am the person who will be photographed and measured.')),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _adult && _isSelf
                ? () => setState(() {
                      p!.adultConfirmed = true;
                      _step = _Step.training;
                    })
                : null,
            child: const Text('Continue'),
          ),
          const SizedBox(height: 8),
          const Text('If you are under 18 you cannot take part. Thank you for your interest.'),
        ]);
      case _Step.training:
        return SignDocumentScreen(
          documentId: 'training_consent',
          title: 'Training Data Consent',
          text: _trainingText!,
          initialName: p!.contact.fullName,
          onSigned: (s) => setState(() {
            p.trainingConsent = s;
            if (p.contact.fullName.isEmpty) p.contact.fullName = s.typedName;
            _record.contact.copyFrom(p.contact);
            _step = _newPerson ? _Step.datasetChoice : _Step.contact;
          }),
          onDecline: () => setState(() {
            if (_newPerson) _store!.people.remove(p);
            _home();
          }),
          declineLabel: 'I do not agree (exit)',
        );
      case _Step.datasetChoice:
        return ListView(padding: const EdgeInsets.all(20), children: [
          const Text('Would you also like to join the Allele Body Dataset Trust?\n\n'
              'If you join, your anonymised data can be licensed to others, and you get an equal share of the money the dataset earns, '
              'held in a trust that Allele manages for contributors. If you do not join, your data stays inside Allele.\n\n'
              'Either way you get the 10% discount.'),
          const SizedBox(height: 20),
          FilledButton(onPressed: () => setState(() => _step = _Step.dataset), child: const Text('Read the Dataset Trust agreement')),
          OutlinedButton(onPressed: () => setState(() => _step = _Step.contact), child: const Text('No thanks, continue')),
        ]);
      case _Step.dataset:
        return SignDocumentScreen(
          documentId: 'dataset_trust_agreement',
          title: 'Dataset Licence and Trust Agreement',
          text: _datasetText!,
          initialName: p!.contact.fullName,
          onSigned: (s) => setState(() {
            p.datasetAgreement = s;
            _step = _Step.contact;
          }),
          onDecline: () => setState(() => _step = _Step.contact),
          declineLabel: 'Skip — do not join the Trust',
        );
      case _Step.contact:
        return ContactScreen(
          key: ValueKey('contact-${p!.personId}'),
          record: _record..datasetAgreement = p.datasetAgreement,
          onDone: () async {
            p.contact.copyFrom(_record.contact);
            await _savePerson(); // the person (and their signatures) now persists
            setState(_goCapture);
          },
        );
      case _Step.returning:
        return ListView(padding: const EdgeInsets.all(20), children: [
          Text(p!.displayName, style: t.titleLarge),
          Text('${p.personId} · submission ${p.submissions.length + 1}'),
          const SizedBox(height: 12),
          Text('You signed the Training Data Consent on ${p.trainingConsent!.signedAt.toLocal().toString().substring(0, 10)}'
              '${p.datasetAgreement != null ? ' and joined the Dataset Trust' : ''}. It still applies to this new submission; '
              'earlier submissions are kept, not replaced.'),
          CheckboxListTile(
            value: _stillAgree,
            onChanged: (v) => setState(() => _stillAgree = v ?? false),
            title: Text('I am ${p.displayName}, I will be the one photographed and measured, and I still agree.'),
            controlAffinity: ListTileControlAffinity.leading,
          ),
          FilledButton(onPressed: _stillAgree ? () => setState(_goCapture) : null, child: const Text('Start scan')),
          TextButton(
              onPressed: () => setState(() {
                    _record.contact.copyFrom(p.contact);
                    _step = _Step.contact;
                  }),
              child: const Text('Update contact details first')),
          TextButton(onPressed: () => setState(() => _step = _Step.training), child: const Text('Read the consent again')),
        ]);
      case _Step.capture:
        return CollectCaptureScreen(
          key: ValueKey(_capture),
          camera: _camera!,
          capture: _capture,
          onDone: () => setState(() => _step = _Step.measure),
        );
      case _Step.measure:
        return Column(children: [
          if (_error != null) MaterialBanner(content: Text(_error!), actions: [TextButton(onPressed: () => setState(() => _error = null), child: const Text('OK'))]),
          Expanded(
            child: MeasurementEntryScreen(
              record: _record,
              personName: p!.displayName,
              previous: p.latest,
              frontAnnotated: _capture.frontAnnotated,
              sideAnnotated: _capture.sideAnnotated,
              onExport: _export,
              onRetake: () => setState(() {
                _capture = CollectCapture();
                _goCapture();
              }),
            ),
          ),
        ]);
      case _Step.exporting:
        return const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 12), Text('Saving…')]));
      case _Step.done:
        return ListView(padding: const EdgeInsets.all(20), children: [
          const Icon(Icons.check_circle, color: Colors.green, size: 64),
          const SizedBox(height: 12),
          Text('Thank you! Submission ${_record.sequence} for ${p!.displayName} is saved.', style: t.titleMedium, textAlign: TextAlign.center),
          Text(_record.submissionId, textAlign: TextAlign.center, style: t.bodySmall),
          const SizedBox(height: 8),
          SelectableText('Saved on this phone:\n${_zip?.path ?? ''}', textAlign: TextAlign.center, style: t.bodySmall),
          const SizedBox(height: 16),
          if (CollectUploader.configured && _exportDir != null && _record.trainingConsent != null)
            UploadPanel(key: ValueKey(_exportDir!.path), folders: [_exportDir!], onFinished: _loadPending),
          const SizedBox(height: 8),
          if (CollectUploader.configured)
            OutlinedButton.icon(
              icon: const Icon(Icons.share),
              label: const Text('Or share the .zip yourself'),
              onPressed: _zip == null ? null : () => CollectExporter.share(_zip!, '${_record.participantId} ${_record.submissionId}'),
            )
          else
            FilledButton.icon(
              icon: const Icon(Icons.share),
              label: const Text('Send to Allele (share the .zip)'),
              onPressed: _zip == null ? null : () => CollectExporter.share(_zip!, '${_record.participantId} ${_record.submissionId}'),
            ),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => setState(_home), child: const Text('Done — back to people')),
        ]);
    }
  }

  @override
  void dispose() {
    _camera?.dispose();
    super.dispose();
  }
}
