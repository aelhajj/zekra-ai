import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/entities.dart';
import '../models/relation_types.dart';
import '../vision/face_embedder.dart';
import 'seed_photos.dart';
import 'zekra_store.dart';

/// Loads a small example family into the local ObjectBox so a freshly
/// installed device has demo-ready content (people graph, today's events,
/// memories, a med schedule, a couple of reminders).
///
/// Reference photos are read from `assets/seed_family/{omar,sarah,mike,
/// layla,dr_khoury}/` — anything bundled there gets embedded by ArcFace and
/// linked to the corresponding [PersonEntity], so face recognition works
/// against the seed family right after a fresh install. Folders may be
/// empty; the seed tolerates zero photos for any given person.
///
/// Idempotent guard: refuses to run if any non-SELF Person already exists,
/// so a caregiver who has already started building a real family graph can't
/// clobber it with a stray button press. Caller should mirror this gate in
/// the UI but the function double-checks defensively.
class DemoSeedSummary {
  final int people;
  final int relationships;
  final int memories;
  final int events;
  final int reminders;
  final int medSchedules;
  final int photos;
  final int faces;

  const DemoSeedSummary({
    required this.people,
    required this.relationships,
    required this.memories,
    required this.events,
    required this.reminders,
    required this.medSchedules,
    required this.photos,
    required this.faces,
  });
}

class DemoSeedRefused implements Exception {
  final String reason;
  const DemoSeedRefused(this.reason);
  @override
  String toString() => 'DemoSeedRefused: $reason';
}

Future<DemoSeedSummary> seedDemoFamily(
  ZekraStore store, {
  required FaceEmbedder embedder,
  void Function(String stage)? onProgress,
}) async {
  final self = store.selfPerson();
  if (self == null) {
    throw const DemoSeedRefused(
      'No SELF profile yet — finish onboarding before loading the sample family.',
    );
  }
  final hasOthers = store.listPeople().any((p) => !p.isSelf);
  if (hasOthers) {
    throw const DemoSeedRefused(
      'A family is already set up. Delete existing people first if you want to reset.',
    );
  }

  const uuid = Uuid();
  final today = DateTime.now();
  final dateOnly = DateTime(today.year, today.month, today.day);

  String iso(DateTime d) => d.toIso8601String();

  // ─── People ──────────────────────────────────────────────────────────────
  final omar = PersonEntity(
    uid: uuid.v4(),
    name: 'Omar',
    description: 'Your husband. You met in Beirut in 1968.',
  );
  final sarah = PersonEntity(
    uid: uuid.v4(),
    name: 'Sarah',
    description: 'Your daughter. Lives nearby, visits often, brings the kids.',
  );
  final mike = PersonEntity(
    uid: uuid.v4(),
    name: 'Mike',
    description: "Sarah's husband. Loves cooking and old films.",
  );
  final layla = PersonEntity(
    uid: uuid.v4(),
    name: 'Layla',
    description: 'Your younger sister. Calls every Sunday.',
  );
  final drKhoury = PersonEntity(
    uid: uuid.v4(),
    name: 'Dr. Khoury',
    description: 'Your family doctor for the past twelve years.',
  );

  onProgress?.call('Writing people, memories, events…');
  for (final p in [omar, sarah, mike, layla, drKhoury]) {
    store.putPerson(p);
  }

  // ─── Relationships (atomic kinship + non-kin tags) ───────────────────────
  // Kinship (directional or symmetric, written via writeRelationship which
  // handles inverses). Patient is SELF.
  store.writeRelationship(self.uid, omar.uid, RelationType.spouse);
  store.writeRelationship(self.uid, sarah.uid, RelationType.parent);
  store.writeRelationship(sarah.uid, mike.uid, RelationType.spouse);
  store.writeRelationship(self.uid, layla.uid, RelationType.sibling);
  store.writeRelationship(self.uid, drKhoury.uid, RelationType.doctor);

  // ─── Memories ────────────────────────────────────────────────────────────
  final memWedding = MemoryEntity(
    uid: uuid.v4(),
    title: "Sarah's wedding, 1995",
    description:
        'A summer afternoon in the village. Mike wore the cream suit, '
        'Sarah carried jasmine. You danced with Omar to the dabke.',
    date: '1995-07-18',
  );
  final memHoneymoon = MemoryEntity(
    uid: uuid.v4(),
    title: 'Honeymoon in Beirut, 1972',
    description:
        'You and Omar took the long bus ride down to Beirut. The corniche '
        'at sunset, fish on the rocks at Raouché, café strong as oil.',
    date: '1972-09-04',
  );
  final memChristmas = MemoryEntity(
    uid: uuid.v4(),
    title: 'Christmas dinner, 2014',
    description:
        'The whole family at the long table — Sarah and Mike brought their '
        'first baby, Layla flew in from Paris. You made the kibbeh.',
    date: '2014-12-25',
  );
  for (final m in [memWedding, memHoneymoon, memChristmas]) {
    store.putMemory(m);
  }
  // Tag memories to people via the backlink-bearing side.
  omar.memories.addAll([memWedding, memHoneymoon, memChristmas]);
  sarah.memories.addAll([memWedding, memChristmas]);
  mike.memories.add(memWedding);
  layla.memories.add(memChristmas);
  for (final p in [omar, sarah, mike, layla]) {
    store.putPerson(p);
  }

  // ─── Events today ────────────────────────────────────────────────────────
  // 3pm visit with Sarah, plus a doctor's appointment late afternoon. Stored
  // as full ISO so _EventCard can extract the time component.
  final visitWithSarah = EventEntity(
    uid: uuid.v4(),
    title: 'Sarah is coming over',
    description: 'Afternoon visit, tea on the balcony.',
    eventDate: iso(dateOnly.add(const Duration(hours: 15))),
    eventType: 'visit',
  )..person.target = sarah;
  final docAppt = EventEntity(
    uid: uuid.v4(),
    title: 'Check-up with Dr. Khoury',
    description: 'Routine appointment.',
    eventDate: iso(dateOnly.add(const Duration(hours: 17, minutes: 30))),
    eventType: 'appointment',
  )..person.target = drKhoury;
  for (final e in [visitWithSarah, docAppt]) {
    store.putEvent(e);
  }

  // ─── Med schedule (and the materializer will spawn its reminders on the
  //     next app-resume cycle, so we don't double-schedule here). ───────────
  final donepezil = MedScheduleEntity(
    uid: uuid.v4(),
    medication: 'Donepezil',
    dosage: '5 mg',
    timesJson: jsonEncode(['09:00']),
    notes: 'Take with breakfast.',
  );
  store.putMedSchedule(donepezil);

  // ─── Reminders (non-medication: a freeform todo + an event-linked one) ──
  final waterPlants = ReminderEntity(
    uid: uuid.v4(),
    title: 'Water the basil on the balcony',
  );
  final callLayla = ReminderEntity(
    uid: uuid.v4(),
    title: 'Call Layla on Sunday',
    content: 'She calls every Sunday at 11.',
    triggerAt: iso(dateOnly.add(const Duration(days: 1, hours: 11))),
  )..person.target = layla;
  for (final r in [waterPlants, callLayla]) {
    store.putReminder(r);
  }

  // ─── Reference photos (optional — folders may be empty) ─────────────────
  // We embed face vectors here so the patient "Who's with me?" flow can
  // recognise the seeded family on a fresh install without going through the
  // caregiver ingest workflow first.
  var totalPhotos = 0;
  var totalFaces = 0;
  for (final p in [omar, sarah, mike, layla, drKhoury]) {
    onProgress?.call('Adding photos for ${p.name}…');
    final result = await seedPhotosForPerson(
      person: p,
      store: store,
      embedder: embedder,
    );
    totalPhotos += result.photoCount;
    totalFaces += result.faceCount;
  }

  return DemoSeedSummary(
    people: 5,
    relationships: 5,
    memories: 3,
    events: 2,
    reminders: 2,
    medSchedules: 1,
    photos: totalPhotos,
    faces: totalFaces,
  );
}
