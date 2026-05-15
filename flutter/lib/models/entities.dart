import 'dart:convert';
import 'package:objectbox/objectbox.dart';

// ─── Person ──────────────────────────────────────────────────────────────────

@Entity()
class PersonEntity {
  @Id()
  int obxId = 0;

  @Unique()
  String uid;

  String name;

  /// Legacy free-text relationship label used by the caregiver-side picker and
  /// the older identify / face-search call sites. Kept while the migration to
  /// canonical [RelationshipEntity] edges + [RelationRole] is in flight; new
  /// code should prefer the graph helpers in `ZekraStore` over this field.
  String relationship;

  /// True for the singleton SELF row (the patient themselves). One per install,
  /// created at onboarding and kept in sync with [PatientProfileEntity]. Face
  /// search and `tell_me_about` filter `isSelf == true` out so the patient
  /// never matches herself and the agent never narrates her back to herself.
  bool isSelf;

  String? dateOfBirth;
  String? description;
  String? notes;

  /// Optional gender used only to refine narrative labels like
  /// sibling→sister/brother and parent→mother/father. Stored as a free
  /// string with the convention `'female' | 'male' | null` (null = unknown,
  /// fall back to gender-neutral term). Never used for filtering or logic.
  String? gender;

  @Backlink('person')
  final faceDetections = ToMany<FaceDetectionEntity>();

  final memories = ToMany<MemoryEntity>();
  final events = ToMany<EventEntity>();

  @Backlink('person')
  final reminders = ToMany<ReminderEntity>();

  PersonEntity({
    required this.uid,
    required this.name,
    this.relationship = '',
    this.isSelf = false,
    this.dateOfBirth,
    this.description,
    this.notes,
    this.gender,
  });
}

// ─── Photo ───────────────────────────────────────────────────────────────────

@Entity()
class PhotoEntity {
  @Id()
  int obxId = 0;

  @Unique()
  String uid;

  String filePath;
  String label;
  String? dateTaken;
  String uploadedAt;
  String caption;
  String location;
  String occasion;

  /// WGS-84 latitude/longitude pulled from EXIF GPSLatitude/GPSLongitude at
  /// ingest time. Null when the photo has no GPS (screenshots, scrubbed
  /// uploads, HEIC on a platform native_exif can't read). Used to auto-link
  /// the photo to a caregiver-onboarded [PlaceEntity] via [place].
  double? gpsLatitude;
  double? gpsLongitude;

  /// EXIF orientation (1–8). Renderer can rotate without re-encoding so the
  /// original file stays untouched on disk.
  int? orientation;

  @Backlink('photo')
  final faces = ToMany<FaceDetectionEntity>();

  /// Auto-resolved during ingest: the [PlaceEntity] the photo was taken at,
  /// inferred by checking [gpsLatitude]/[gpsLongitude] against each saved
  /// place's `radiusMeters`. Null when GPS is missing or no place matches.
  final place = ToOne<PlaceEntity>();

  PhotoEntity({
    required this.uid,
    required this.filePath,
    required this.label,
    this.dateTaken,
    String? uploadedAt,
    this.caption = '',
    this.location = '',
    this.occasion = '',
    this.gpsLatitude,
    this.gpsLongitude,
    this.orientation,
  }) : uploadedAt = uploadedAt ?? DateTime.now().toIso8601String();
}

// ─── FaceDetection ───────────────────────────────────────────────────────────

@Entity()
class FaceDetectionEntity {
  @Id()
  int obxId = 0;

  @Unique()
  String uid;

  double detectionScore;
  String? ageEra;
  String thumbnailPath;

  @HnswIndex(dimensions: 512)
  @Property(type: PropertyType.floatVector)
  List<double>? embedding;

  /// Bounding box stored as JSON string: [x1, y1, x2, y2].
  String? boundingBoxJson;

  List<double>? get boundingBox =>
      boundingBoxJson == null ? null : (jsonDecode(boundingBoxJson!) as List).cast<double>();

  set boundingBox(List<double>? value) =>
      boundingBoxJson = value == null ? null : jsonEncode(value);

  final photo = ToOne<PhotoEntity>();
  final person = ToOne<PersonEntity>();

  FaceDetectionEntity({
    required this.uid,
    required this.detectionScore,
    this.ageEra,
    required this.thumbnailPath,
    this.embedding,
    this.boundingBoxJson,
  });
}

// ─── Memory ──────────────────────────────────────────────────────────────────

@Entity()
class MemoryEntity {
  @Id()
  int obxId = 0;

  @Unique()
  String uid;

  String title;
  String description;
  String? date;
  String createdAt;
  String updatedAt;

  /// People involved in this memory. Backlinked via PersonEntity.memories.
  @Backlink('memories')
  final people = ToMany<PersonEntity>();

  /// Optional photo this memory is built around — the wedding photo for
  /// "Wedding 1985", a snapshot for "Trip to the lake". 1:1: each memory
  /// has at most one photo, each photo belongs to at most one memory.
  /// Memories without a photo (e.g. "Mom's apple pie story") leave this null.
  final photo = ToOne<PhotoEntity>();

  MemoryEntity({
    required this.uid,
    required this.title,
    required this.description,
    this.date,
    String? createdAt,
    String? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now().toIso8601String(),
        updatedAt = updatedAt ?? DateTime.now().toIso8601String();
}

// ─── Event ───────────────────────────────────────────────────────────────────

@Entity()
class EventEntity {
  @Id()
  int obxId = 0;

  @Unique()
  String uid;

  String title;
  String? description;
  String? location;
  String eventDate;
  String eventType;
  String createdAt;
  String updatedAt;

  final person = ToOne<PersonEntity>();

  EventEntity({
    required this.uid,
    required this.title,
    this.description,
    this.location,
    required this.eventDate,
    required this.eventType,
    String? createdAt,
    String? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now().toIso8601String(),
        updatedAt = updatedAt ?? DateTime.now().toIso8601String();
}

// ─── Reminder ────────────────────────────────────────────────────────────────

@Entity()
class ReminderEntity {
  @Id()
  int obxId = 0;

  @Unique()
  String uid;

  String title;
  String content;
  String? triggerAt;
  String? recurrence;
  String category;
  bool done;
  String createdAt;
  String updatedAt;

  final person = ToOne<PersonEntity>();
  final event = ToOne<EventEntity>();
  final medSchedule = ToOne<MedScheduleEntity>();

  ReminderEntity({
    required this.uid,
    required this.title,
    this.content = '',
    this.triggerAt,
    this.recurrence,
    this.category = 'todo',
    this.done = false,
    String? createdAt,
    String? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now().toIso8601String(),
        updatedAt = updatedAt ?? DateTime.now().toIso8601String();
}

// ─── Note ────────────────────────────────────────────────────────────────────

@Entity()
class NoteEntity {
  @Id()
  int obxId = 0;

  @Unique()
  String uid;

  String topic;
  String content;

  /// Stored as `NoteKind.value` (e.g. `'object'`, `'routine'`,
  /// `'preference'`, `'fact'`, `'event'`). Field name is kept as `category`
  /// for ObjectBox schema stability — historic rows may still hold the
  /// legacy strings (`volatile`, `slow_decay`, `permanent`) which
  /// `NoteKind.fromValue` maps to the modern kinds at read time.
  String category;

  String? eventExpires;
  String observedAt;

  NoteEntity({
    required this.uid,
    required this.topic,
    required this.content,
    this.category = 'object',
    this.eventExpires,
    String? observedAt,
  }) : observedAt = observedAt ?? DateTime.now().toIso8601String();
}

// ─── MedSchedule ─────────────────────────────────────────────────────────────

@Entity()
class MedScheduleEntity {
  @Id()
  int obxId = 0;

  @Unique()
  String uid;

  String medication;
  String dosage;

  /// JSON-encoded list of time strings, e.g. '["08:00","20:00"]'.
  String timesJson;

  List<String> get times => (jsonDecode(timesJson) as List).cast<String>();
  set times(List<String> value) => timesJson = jsonEncode(value);

  String? notes;
  bool active;

  @Backlink('medSchedule')
  final logs = ToMany<MedLogEntity>();

  @Backlink('medSchedule')
  final reminders = ToMany<ReminderEntity>();

  MedScheduleEntity({
    required this.uid,
    required this.medication,
    required this.dosage,
    required this.timesJson,
    this.notes,
    this.active = true,
  });
}

// ─── MedLog ──────────────────────────────────────────────────────────────────

@Entity()
class MedLogEntity {
  @Id()
  int obxId = 0;

  @Unique()
  String uid;

  String takenAt;
  String confirmedBy;
  String? notes;

  /// Caregiver-resolved "skipped" doses — distinguishes a deliberate skip from
  /// a "Taken" log so the unverified-doses panel and adherence rollups don't
  /// count them as confirmations. Defaults false; legacy rows read as taken.
  bool skipped;

  final medSchedule = ToOne<MedScheduleEntity>();

  MedLogEntity({
    required this.uid,
    String? takenAt,
    required this.confirmedBy,
    this.notes,
    this.skipped = false,
  }) : takenAt = takenAt ?? DateTime.now().toIso8601String();
}

// ─── Settings (singleton — caregiver auth state) ─────────────────────────────
//
// One row per install. Holds only auth/runtime fields (PIN hash, lockout state,
// biometric flag). Patient identity lives in PatientProfileEntity below —
// different lifecycle, different access patterns.

@Entity()
class SettingsEntity {
  @Id()
  int obxId = 0;

  /// SHA-256(pin || salt) hex string. Empty until onboarding completes.
  String pinHash;

  /// Per-install random salt (base64). Generated once at onboarding.
  String pinSalt;

  /// Wrong-PIN attempts since last successful entry. Reset on success.
  int failedAttempts;

  /// Epoch milliseconds when lockout expires; null when not locked out.
  int? lockoutUntilMs;

  /// Caregiver opted into biometric shortcut during onboarding.
  bool biometricEnabled;

  /// Patient toggled the chat speaker on. Persisted so the preference survives
  /// app relaunch — without it the patient has to re-enable TTS each session.
  bool speakRepliesEnabled;

  SettingsEntity({
    this.pinHash = '',
    this.pinSalt = '',
    this.failedAttempts = 0,
    this.lockoutUntilMs,
    this.biometricEnabled = false,
    this.speakRepliesEnabled = true,
  });
}

// ─── PatientProfile (singleton — patient identity) ───────────────────────────
//
// One row per install. Distinct from PersonEntity, which models people *in* the
// patient's life (family, doctors, friends). PatientProfileEntity is the
// patient themselves — referenced by patient-mode greeting, emergency-call
// surface, and "Hand back to {name}" caregiver exit.

@Entity()
class PatientProfileEntity {
  @Id()
  int obxId = 0;

  /// Legal/full name. Required (set during onboarding).
  String name;

  /// What the patient likes to be called. Falls back to [name] when empty.
  String preferredName;

  /// ISO date 'YYYY-MM-DD'. Empty when caregiver skipped DOB at setup.
  String dateOfBirth;

  /// Free-text caregiver notes about the patient. Empty allowed.
  String description;

  /// Home address. Used by patient orientation home and wandering recovery.
  String homeAddress;

  /// Emergency contact — split fields for tap-to-call surface (Phase 7).
  String emergencyContactName;
  String emergencyContactPhone;
  String emergencyContactRelationship;

  /// Primary caregiver's phone, surfaced verbatim by the agent's `get_help`
  /// step 3. Distinct from the emergency contact: a daughter who lives with
  /// the patient is the caregiver; an out-of-state son is the emergency
  /// contact for medical escalation. Empty string until onboarding fills it.
  String caregiverPhone;

  /// Primary caregiver's name. Drives the auto-linked `caregiver(SELF, them)`
  /// edge written by [PatientProfileRepository.save]. Tracked across saves so
  /// renames update the existing Person row in place. Empty until onboarding.
  String caregiverName;

  PatientProfileEntity({
    required this.name,
    this.preferredName = '',
    this.dateOfBirth = '',
    this.description = '',
    this.homeAddress = '',
    this.emergencyContactName = '',
    this.emergencyContactPhone = '',
    this.emergencyContactRelationship = '',
    this.caregiverPhone = '',
    this.caregiverName = '',
  });
}

// ─── Place (caregiver-onboarded location) ────────────────────────────────────
//
// One row per labelled location the caregiver wants the agent to recognise
// (Home, Doctor's office, daughter's house). Surfaced into the chat-time
// `Location:` system-prompt block via Wi-Fi-first → GPS-fallback inference
// in `LocationService`.

@Entity()
class PlaceEntity {
  @Id()
  int obxId = 0;

  @Unique()
  String uid;

  /// Human label read into the system prompt verbatim — e.g. "Home", "Dr.
  /// Samir's office", "Sarah's house".
  String label;

  /// WGS-84 latitude in decimal degrees.
  double latitude;

  /// WGS-84 longitude in decimal degrees.
  double longitude;

  /// Radius in metres for the GPS-match check. 50m is a tight indoor radius;
  /// 200m suits a clinic complex; the caregiver picks per place.
  double radiusMeters;

  /// SSID of the Wi-Fi network at this place, if the caregiver was connected
  /// when they marked it. Android-only — iOS gates SSID reads behind a
  /// hard-to-obtain entitlement, so iOS Places fall back to GPS.
  String? wifiSsid;

  String createdAt;

  PlaceEntity({
    required this.uid,
    required this.label,
    required this.latitude,
    required this.longitude,
    this.radiusMeters = 75,
    this.wifiSsid,
    String? createdAt,
  }) : createdAt = createdAt ?? DateTime.now().toIso8601String();
}

// ─── Relationship (Person ↔ Person with type) ────────────────────────────────

@Entity()
class RelationshipEntity {
  @Id()
  int obxId = 0;

  String relationType;

  final fromPerson = ToOne<PersonEntity>();
  final toPerson = ToOne<PersonEntity>();

  RelationshipEntity({
    required this.relationType,
  });
}
