import 'dart:convert';
import 'dart:math' as math;

/// Where a landmark line is drawn on the guide photos.
enum LandmarkSpan { torso, leftLeg, rightLeg, leftArm, rightArm }

/// A tape-measure site for the training dataset. Ids match the app's
/// measurement table where one exists, so scan and tape can be compared.
class LandmarkDef {
  final int number;
  final String id;
  final String label;
  final String howTo;
  final bool jeansCritical;
  final LandmarkSpan span;
  const LandmarkDef(this.number, this.id, this.label, this.howTo, {required this.span, this.jeansCritical = false});
}

const List<LandmarkDef> kLandmarks = [
  LandmarkDef(1, 'allele_chest_circ', 'Bust / chest',
      'Horizontal across the nipples, arms down.', span: LandmarkSpan.torso),
  LandmarkDef(2, 'allele_underbust_circ', 'Underbust',
      'Directly under the chest, at the fold under the breast or pectoral.', span: LandmarkSpan.torso),
  LandmarkDef(3, 'waist_natural_circ', 'Natural waist',
      'Bend sideways: the crease that forms at the side of the torso. If none forms, midway between the lowest rib and the top of the hip bone, at the side.',
      span: LandmarkSpan.torso, jeansCritical: true),
  LandmarkDef(4, 'allele_navel_circ', 'Belly at navel', 'Horizontal through the navel (belly button).',
      span: LandmarkSpan.torso, jeansCritical: true),
  LandmarkDef(5, 'allele_abdomen_max_circ', 'Belly, fullest',
      'Fullest part of the belly, if different from the navel. Leave blank if the same.', span: LandmarkSpan.torso, jeansCritical: true),
  LandmarkDef(6, 'highhip_circ', 'High hip',
      'Press in at the side to find the top edge of the hip bone; tape horizontal there (over the belly if it overhangs — note it).',
      span: LandmarkSpan.torso, jeansCritical: true),
  LandmarkDef(7, 'hip_circ', 'Seat / hip', 'Fullest part of the buttocks, seen from the side.',
      span: LandmarkSpan.torso, jeansCritical: true),
  LandmarkDef(8, 'leg_thigh_upper_circ_left', 'Upper thigh (L)',
      'Just below where the buttock meets the back of the thigh (gluteal fold). Left leg.', span: LandmarkSpan.leftLeg, jeansCritical: true),
  LandmarkDef(9, 'leg_thigh_upper_circ_right', 'Upper thigh (R)', 'Same as above, right leg.', span: LandmarkSpan.rightLeg, jeansCritical: true),
  LandmarkDef(10, 'leg_thigh_mid_circ_left', 'Mid-thigh (L)', 'Halfway between crotch and knee. Left leg.',
      span: LandmarkSpan.leftLeg, jeansCritical: true),
  LandmarkDef(11, 'leg_thigh_mid_circ_right', 'Mid-thigh (R)', 'Halfway between crotch and knee. Right leg.',
      span: LandmarkSpan.rightLeg, jeansCritical: true),
  LandmarkDef(12, 'leg_knee_circ_left', 'Knee (L)', 'Centre of the kneecap, leg straight.', span: LandmarkSpan.leftLeg, jeansCritical: true),
  LandmarkDef(13, 'leg_knee_circ_right', 'Knee (R)', 'Centre of the kneecap, leg straight.', span: LandmarkSpan.rightLeg, jeansCritical: true),
  LandmarkDef(14, 'leg_calf_circ_left', 'Calf (L)', 'Fullest part of the calf.', span: LandmarkSpan.leftLeg),
  LandmarkDef(15, 'leg_calf_circ_right', 'Calf (R)', 'Fullest part of the calf.', span: LandmarkSpan.rightLeg),
  LandmarkDef(16, 'allele_bicep_circ_left', 'Bicep (L)', 'Midway from shoulder tip to elbow, arm relaxed and hanging.',
      span: LandmarkSpan.leftArm),
  LandmarkDef(17, 'allele_bicep_circ_right', 'Bicep (R)', 'Midway from shoulder tip to elbow, arm relaxed and hanging.',
      span: LandmarkSpan.rightArm),
];

/// One tape-measure row. All lengths stored in centimetres.
class TapeRow {
  final LandmarkDef def;
  double? tapeHeightCm; // floor to tape, standing in the scan position
  double? relaxedCm; // tape just touching the skin
  double? snugCm; // tape pulled snug, as usually measured
  String note = '';
  TapeRow(this.def);

  Map<String, dynamic> toJson() => {
        'number': def.number,
        'id': def.id,
        'label': def.label,
        'tape_height_cm': tapeHeightCm,
        'relaxed_cm': relaxedCm,
        'snug_cm': snugCm,
        'note': note,
      };
}

class ContactInfo {
  String fullName = '';
  String email = '';
  String phone = '';
  String mailingAddress = '';
  String beneficiaryName = '';
  String beneficiaryContact = '';

  Map<String, dynamic> toJson() => {
        'full_name': fullName,
        'email': email,
        'phone': phone,
        'mailing_address': mailingAddress,
        'beneficiary_name': beneficiaryName,
        'beneficiary_contact': beneficiaryContact,
      };

  static ContactInfo fromJson(Map<String, dynamic> j) => ContactInfo()
    ..fullName = j['full_name'] as String? ?? ''
    ..email = j['email'] as String? ?? ''
    ..phone = j['phone'] as String? ?? ''
    ..mailingAddress = j['mailing_address'] as String? ?? ''
    ..beneficiaryName = j['beneficiary_name'] as String? ?? ''
    ..beneficiaryContact = j['beneficiary_contact'] as String? ?? '';

  void copyFrom(ContactInfo o) => this
    ..fullName = o.fullName
    ..email = o.email
    ..phone = o.phone
    ..mailingAddress = o.mailingAddress
    ..beneficiaryName = o.beneficiaryName
    ..beneficiaryContact = o.beneficiaryContact;
}

class SignedConsent {
  final String documentId; // e.g. 'training_consent'
  final String version;
  final String textSha256;
  final String typedName;
  final DateTime signedAt;
  final List<int> signaturePng;
  const SignedConsent(this.documentId, this.version, this.textSha256, this.typedName, this.signedAt, this.signaturePng);

  Map<String, dynamic> toJson() => {
        'document': documentId,
        'version': version,
        'text_sha256': textSha256,
        'typed_name': typedName,
        'signed_at': signedAt.toIso8601String(),
        'signed_at_utc': signedAt.toUtc().toIso8601String(),
        'electronic_signature': true,
        'signature_image': 'signature_$documentId.png',
      };

  /// Local storage form (includes the signature image).
  Map<String, dynamic> toStore() => {...toJson(), 'signature_png_b64': base64Encode(signaturePng)};

  static SignedConsent fromStore(Map<String, dynamic> j) => SignedConsent(
        j['document'] as String,
        j['version'] as String,
        j['text_sha256'] as String,
        j['typed_name'] as String,
        DateTime.parse(j['signed_at'] as String),
        base64Decode(j['signature_png_b64'] as String? ?? ''),
      );
}

/// What the participant wore for a submission (several are useful).
const List<String> kClothingOptions = [
  'Briefs / underwear',
  'Boxer briefs',
  'Bra and underwear',
  'Leggings / tights',
  'Swimwear',
  'Leotard / bodysuit',
  'Shorts',
  'Other',
];

/// One submission (one scan + tape table) by one participant. A participant
/// (person) can make many submissions; none replaces another.
class CollectRecord {
  final String participantId;
  final String submissionId;
  final DateTime startedAt;
  int sequence = 1; // this person's nth submission on this phone
  String clothing = '';
  /// Advisory sanity note: '' when consistent with this person's previous
  /// submission (or for a first one); otherwise the changes that exceeded the
  /// expected deviation for the time between. Never used to drop data.
  String consistencyFlag = '';
  bool adultConfirmed = false;
  SignedConsent? trainingConsent;
  SignedConsent? datasetAgreement; // optional
  final ContactInfo contact = ContactInfo();

  double? heightCm;
  double? weightKg;
  String sex = ''; // optional, free text
  String measuredBy = '';
  String tapeNotes = '';
  bool stickersUsed = false;
  final List<TapeRow> rows = [for (final d in kLandmarks) TapeRow(d)];

  CollectRecord(this.participantId, this.startedAt, {String? submissionId}) : submissionId = submissionId ?? newSubmissionId(startedAt);

  static String newParticipantId() {
    final r = math.Random.secure();
    return 'P${List.generate(6, (_) => r.nextInt(16).toRadixString(16)).join().toUpperCase()}';
  }

  /// Dated, unique: S20261130T153012-AB12 (local time of the scan).
  static String newSubmissionId(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    final r = math.Random.secure();
    final tail = List.generate(4, (_) => r.nextInt(16).toRadixString(16)).join().toUpperCase();
    return 'S${t.year}${two(t.month)}${two(t.day)}T${two(t.hour)}${two(t.minute)}${two(t.second)}-$tail';
  }

  double? relaxed(String id) => rows.firstWhere((r) => r.def.id == id).relaxedCm;

  /// CSV in the dataset layout (tools/refine reads it).
  String measurementsCsv() {
    final b = StringBuffer('number,id,label,tape_height_cm,relaxed_cm,snug_cm,note\n');
    String f(double? v) => v == null ? '' : v.toStringAsFixed(1);
    String q(String s) => '"${s.replaceAll('"', '""')}"';
    for (final r in rows) {
      b.writeln('${r.def.number},${r.def.id},${q(r.def.label)},${f(r.tapeHeightCm)},${f(r.relaxedCm)},${f(r.snugCm)},${q(r.note)}');
    }
    return b.toString();
  }

  /// One flat row of labels for the index sheet / labels.csv. No contact
  /// details or names (measuredBy is omitted for that reason).
  Map<String, Object?> summaryRow({required String appVersion, required String platform, required String deviceModel}) {
    double? r1(double? v) => v == null ? null : double.parse(v.toStringAsFixed(1));
    return {
      'submission_id': submissionId,
      'submission_date': startedAt.toIso8601String(),
      'sequence': sequence,
      'clothing': clothing,
      'consistency_flag': consistencyFlag,
      'app_version': appVersion,
      'platform': platform,
      'device_model': deviceModel,
      'height_cm': r1(heightCm),
      'weight_kg': r1(weightKg),
      'sex': sex,
      'stickers_used': stickersUsed,
      'trust_member': datasetAgreement != null,
      'training_consent_version': trainingConsent?.version,
      for (final row in rows) ...{
        '${row.def.id}__tape_height_cm': r1(row.tapeHeightCm),
        '${row.def.id}__relaxed_cm': r1(row.relaxedCm),
        '${row.def.id}__snug_cm': r1(row.snugCm),
      },
    };
  }
}
