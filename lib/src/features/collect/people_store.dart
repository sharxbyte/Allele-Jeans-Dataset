import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'collect_models.dart';

/// Girths compared between a person's submissions (jeans-critical torso sites).
const List<String> kConsistencyGirths = ['waist_natural_circ', 'highhip_circ', 'hip_circ', 'allele_navel_circ'];

/// Key numbers of one earlier submission, kept to sanity-check the next one.
class SubmissionSummary {
  final String submissionId;
  final DateTime date;
  final double? heightCm, weightKg;
  final Map<String, double> girthsCm;
  final String clothing;
  const SubmissionSummary(this.submissionId, this.date, this.heightCm, this.weightKg, this.girthsCm, this.clothing);

  factory SubmissionSummary.of(CollectRecord r) => SubmissionSummary(r.submissionId, r.startedAt, r.heightCm, r.weightKg, {
        for (final id in kConsistencyGirths)
          if ((r.relaxed(id) ?? r.rows.firstWhere((x) => x.def.id == id).snugCm) != null)
            id: (r.relaxed(id) ?? r.rows.firstWhere((x) => x.def.id == id).snugCm)!,
      }, r.clothing);

  Map<String, dynamic> toJson() => {
        'submission_id': submissionId,
        'date': date.toIso8601String(),
        'height_cm': heightCm,
        'weight_kg': weightKg,
        'girths_cm': girthsCm,
        'clothing': clothing,
      };

  static SubmissionSummary fromJson(Map<String, dynamic> j) => SubmissionSummary(
        j['submission_id'] as String,
        DateTime.parse(j['date'] as String),
        (j['height_cm'] as num?)?.toDouble(),
        (j['weight_kg'] as num?)?.toDouble(),
        {for (final e in ((j['girths_cm'] as Map?) ?? const {}).entries) e.key as String: (e.value as num).toDouble()},
        j['clothing'] as String? ?? '',
      );
}

/// Healthy-change limits between two submissions of the same adult. Beyond
/// these, the numbers are more likely a typo or a different person than real
/// change: weight about 1 kg/week (sustained healthy loss/gain is ~0.5–1 kg),
/// girths about 1.5 cm/week, height not at all — each plus measurement noise.
class ChangeLimits {
  static const double weightNoiseKg = 2.0, weightPerWeekKg = 1.0;
  static const double girthNoiseCm = 3.0, girthPerWeekCm = 1.5;
  static const double heightNoiseCm = 2.0;

  /// Problems found comparing [now] with the most recent earlier submission.
  static List<String> check(SubmissionSummary earlier, SubmissionSummary now) {
    final weeks = (now.date.difference(earlier.date).inHours.abs() / (24 * 7)).clamp(0.0, 520.0);
    final when = earlier.date.toLocal().toString().substring(0, 10);
    final out = <String>[];
    if (earlier.heightCm != null && now.heightCm != null && (now.heightCm! - earlier.heightCm!).abs() > heightNoiseCm) {
      out.add('height ${_d(now.heightCm! - earlier.heightCm!)} cm since $when');
    }
    if (earlier.weightKg != null && now.weightKg != null) {
      final allowed = weightNoiseKg + weightPerWeekKg * weeks;
      if ((now.weightKg! - earlier.weightKg!).abs() > allowed) {
        out.add('weight ${_d(now.weightKg! - earlier.weightKg!)} kg since $when (limit ±${allowed.toStringAsFixed(1)})');
      }
    }
    for (final e in now.girthsCm.entries) {
      final before = earlier.girthsCm[e.key];
      if (before == null) continue;
      final allowed = girthNoiseCm + girthPerWeekCm * weeks;
      if ((e.value - before).abs() > allowed) {
        out.add('${_label(e.key)} ${_d(e.value - before)} cm since $when (limit ±${allowed.toStringAsFixed(1)})');
      }
    }
    return out;
  }

  static String _d(double v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)}';
  static String _label(String id) => kLandmarks.firstWhere((d) => d.id == id).label;
}

/// A person who scans on this phone. No PIN: this is the test/collection app.
class Person {
  final String personId;
  final DateTime createdAt;
  bool adultConfirmed = false;
  SignedConsent? trainingConsent;
  SignedConsent? datasetAgreement;
  final ContactInfo contact = ContactInfo();
  final List<SubmissionSummary> submissions = [];
  Person(this.personId, this.createdAt);

  String get displayName => contact.fullName.isEmpty ? personId : contact.fullName;
  SubmissionSummary? get latest => submissions.isEmpty ? null : (submissions.toList()..sort((a, b) => a.date.compareTo(b.date))).last;

  Map<String, dynamic> toJson() => {
        'person_id': personId,
        'created_at': createdAt.toIso8601String(),
        'adult_confirmed': adultConfirmed,
        'training_consent': trainingConsent?.toStore(),
        'dataset_agreement': datasetAgreement?.toStore(),
        'contact': contact.toJson(),
        'submissions': [for (final s in submissions) s.toJson()],
      };

  static Person fromJson(Map<String, dynamic> j) {
    final p = Person(j['person_id'] as String, DateTime.parse(j['created_at'] as String))..adultConfirmed = j['adult_confirmed'] == true;
    if (j['training_consent'] != null) p.trainingConsent = SignedConsent.fromStore((j['training_consent'] as Map).cast<String, dynamic>());
    if (j['dataset_agreement'] != null) p.datasetAgreement = SignedConsent.fromStore((j['dataset_agreement'] as Map).cast<String, dynamic>());
    p.contact.copyFrom(ContactInfo.fromJson(((j['contact'] as Map?) ?? const {}).cast<String, dynamic>()));
    p.submissions.addAll([for (final s in (j['submissions'] as List? ?? const [])) SubmissionSummary.fromJson((s as Map).cast<String, dynamic>())]);
    return p;
  }
}

/// People on this phone, stored as plain JSON (unencrypted by design in the
/// collection app; the same details are exported to Allele anyway).
class PeopleStore {
  final File file;
  final List<Person> people = [];
  PeopleStore(this.file);

  static Future<PeopleStore> open() async {
    final dir = await getApplicationDocumentsDirectory();
    final s = PeopleStore(File('${dir.path}/allele_collect_people.json'));
    await s.load();
    return s;
  }

  Future<void> load() async {
    people.clear();
    if (!await file.exists()) return;
    try {
      final j = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      people.addAll([for (final p in (j['people'] as List? ?? const [])) Person.fromJson((p as Map).cast<String, dynamic>())]);
    } catch (_) {
      // A damaged file must not block collection; the next save rewrites it.
    }
  }

  Future<void> save() async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode({'version': 1, 'people': [for (final p in people) p.toJson()]}), flush: true);
    await tmp.rename(file.path);
  }

  Person add() {
    String id;
    do {
      id = CollectRecord.newParticipantId();
    } while (people.any((p) => p.personId == id));
    final p = Person(id, DateTime.now());
    people.add(p);
    return p;
  }

  Future<void> remove(Person p) async {
    people.remove(p);
    await save();
  }
}
