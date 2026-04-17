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
  String relationship;
  String? dateOfBirth;
  String? description;
  String? notes;

  @Backlink('person')
  final faceDetections = ToMany<FaceDetectionEntity>();

  final memories = ToMany<MemoryEntity>();
  final events = ToMany<EventEntity>();

  @Backlink('person')
  final reminders = ToMany<ReminderEntity>();

  PersonEntity({
    required this.uid,
    required this.name,
    required this.relationship,
    this.dateOfBirth,
    this.description,
    this.notes,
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

  @Backlink('photo')
  final faces = ToMany<FaceDetectionEntity>();

  PhotoEntity({
    required this.uid,
    required this.filePath,
    required this.label,
    this.dateTaken,
    String? uploadedAt,
    this.caption = '',
    this.location = '',
    this.occasion = '',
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
  String eventDate;
  String eventType;
  String createdAt;
  String updatedAt;

  final person = ToOne<PersonEntity>();

  EventEntity({
    required this.uid,
    required this.title,
    this.description,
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

  /// Stored as DecayCategory.value string.
  String category;

  String? eventExpires;
  String observedAt;

  NoteEntity({
    required this.uid,
    required this.topic,
    required this.content,
    this.category = 'volatile',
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

  final medSchedule = ToOne<MedScheduleEntity>();

  MedLogEntity({
    required this.uid,
    String? takenAt,
    required this.confirmedBy,
    this.notes,
  }) : takenAt = takenAt ?? DateTime.now().toIso8601String();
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
