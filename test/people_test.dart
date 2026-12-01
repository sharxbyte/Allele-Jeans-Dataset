import 'dart:io';

import 'package:allele_collect/src/features/collect/collect_models.dart';
import 'package:allele_collect/src/features/collect/people_store.dart';
import 'package:flutter_test/flutter_test.dart';

SubmissionSummary _s(DateTime d, {double? h = 172.7, double? w = 120, double waist = 104, double hip = 108}) =>
    SubmissionSummary('S', d, h, w, {'waist_natural_circ': waist, 'hip_circ': hip}, 'Boxer briefs');

void main() {
  final t0 = DateTime(2026, 11, 1, 10);

  test('normal day-to-day and week-to-week variation passes', () {
    expect(ChangeLimits.check(_s(t0), _s(t0.add(const Duration(days: 1)), w: 121.5, waist: 106)), isEmpty);
    // 4 weeks: up to 2 + 4 = 6 kg and 3 + 6 = 9 cm.
    expect(ChangeLimits.check(_s(t0), _s(t0.add(const Duration(days: 28)), w: 114.5, waist: 96)), isEmpty);
  });

  test('implausible changes are reported', () {
    final later = t0.add(const Duration(days: 7));
    final issues = ChangeLimits.check(_s(t0), _s(later, h: 180, w: 110, waist: 92));
    expect(issues.length, 3); // height, weight, waist
    expect(issues.any((i) => i.startsWith('height')), isTrue);
    expect(issues.any((i) => i.startsWith('weight -10.0')), isTrue);
    expect(issues.any((i) => i.contains('Natural waist')), isTrue);
  });

  test('missing values are not compared', () {
    expect(ChangeLimits.check(_s(t0, w: null), _s(t0.add(const Duration(days: 1)), w: 80)), isEmpty);
  });

  test('submission ids are dated and unique', () {
    final t = DateTime(2026, 11, 30, 15, 30, 12);
    final ids = {for (int i = 0; i < 30; i++) CollectRecord.newSubmissionId(t)};
    expect(ids.length, 30);
    expect(ids.every((s) => RegExp(r'^S20261130T153012-[0-9A-F]{4}$').hasMatch(s)), isTrue);
  });

  test('people store round-trips people, consents and submissions', () async {
    final dir = await Directory.systemTemp.createTemp('people');
    final store = PeopleStore(File('${dir.path}/people.json'));
    final p = store.add()
      ..adultConfirmed = true
      ..trainingConsent = SignedConsent('training_consent', '0.1', 'abc', 'Jo Example', t0, [1, 2, 3]);
    p.contact.email = 'jo@example.com';
    final r = CollectRecord(p.personId, t0)
      ..heightCm = 170
      ..weightKg = 80
      ..clothing = 'Swimwear';
    r.rows.firstWhere((x) => x.def.id == 'waist_natural_circ').relaxedCm = 90;
    p.submissions.add(SubmissionSummary.of(r));
    await store.save();

    final again = PeopleStore(File('${dir.path}/people.json'));
    await again.load();
    final q = again.people.single;
    expect(q.personId, p.personId);
    expect(q.trainingConsent!.signaturePng, [1, 2, 3]);
    expect(q.contact.email, 'jo@example.com');
    expect(q.displayName, 'Jo Example'.isEmpty ? q.personId : q.personId); // name comes from contact
    expect(q.latest!.girthsCm['waist_natural_circ'], 90);
    expect(q.latest!.clothing, 'Swimwear');
    expect(q.latest!.submissionId, r.submissionId);
  });
}
