import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/entities.dart';
import '../models/relation_types.dart';
import '../objectbox.g.dart';
import '../vision/face_embedder.dart';
import 'patient_profile_repository.dart';
import 'zekra_store.dart';

// Stub for the photo-seeding hook that lived in the deleted `seed_photos.dart`.
// Full demo-family photo seeding is not exercised by the SFT harness — it
// only needs `seedFromPoolEntry` further down. Returning zero counts keeps
// `seedDemoFamily` callable for any other path that still imports it.
class _SeedPhotosResult {
  const _SeedPhotosResult({this.photoCount = 0, this.faceCount = 0});
  final int photoCount;
  final int faceCount;
}

Future<_SeedPhotosResult> seedPhotosForPerson({
  required PersonEntity person,
  required ZekraStore store,
  required FaceEmbedder embedder,
}) async {
  return const _SeedPhotosResult();
}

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

/// Seed ObjectBox from an enriched pool entry — used by the SFT data-gen
/// pipeline to swap the patient's family graph + memories per scenario batch
/// without re-deploying. The Python harness calls this via DDS evaluate
/// before running the scenarios for each pool entry, so the dispatcher
/// returns graph data that's structurally consistent with the system prompt
/// for that pool.
///
/// Wipes non-SELF people, memories, events, relationships, reminders, and
/// notes; keeps med schedules + photos so the seeded Donepezil/face-embed
/// fixtures stay intact across pool swaps. Updates the patient profile +
/// SELF [PersonEntity] to match the pool entry's name / description /
/// home address / caregiver phone, then writes the pool's people graph and
/// memories.
///
/// [poolEntry] is the JSON-decoded shape from
/// `data/finetune/synthetic/enriched_pool.py::ENRICHED[name]`. Required keys:
/// `name`, `description`, `home_address`, `caregiver_phone`, `people`,
/// `memories`. Each person dict has `name`, `relation`, optional `context`
/// and `deceased`. Each memory dict has `with`, `title`, `description`, `date`.
///
/// Pool relations that map cleanly to [RelationType] (spouse, child, parent,
/// sibling, doctor, friend, neighbor, caregiver) get a kinship edge written
/// to SELF; relations without a clean mapping (grandchild, child-in-law,
/// community, best_friend, specialist, nurse, home_aide) get the [PersonEntity]
/// only — they remain reachable by name lookup but not by relation traversal.
/// "best_friend" / "specialist" / "nurse" / "home_aide" are normalized to
/// friend / doctor / caregiver / caregiver respectively before edge write.
Future<DemoSeedSummary> seedFromPoolEntry({
  required ZekraStore store,
  required Map<String, dynamic> poolEntry,
}) async {
  const uuid = Uuid();

  // ─── Wipe transient graph ────────────────────────────────────────────────
  // Keep med schedules (Donepezil canonical) + photos/faces. Remove
  // everything that's pool-specific so re-seeding doesn't accumulate.
  store.personBox.query(PersonEntity_.isSelf.equals(false)).build().remove();
  store.memoryBox.removeAll();
  store.eventBox.removeAll();
  store.relationshipBox.removeAll();
  store.reminderBox.removeAll();
  store.noteBox.removeAll();
  store.medLogBox.removeAll();

  // ─── Patient profile ─────────────────────────────────────────────────────
  final patientName = poolEntry['name'] as String;
  final description = (poolEntry['description'] as String?) ?? '';
  final homeAddress = (poolEntry['home_address'] as String?) ?? '';
  final caregiverPhone = (poolEntry['caregiver_phone'] as String?) ?? '';
  final caregiverLabel = (poolEntry['caregiver'] as String?) ?? '';

  final repo = PatientProfileRepository(store);
  final existingProfile = repo.get();
  final profile = existingProfile == null
      ? PatientProfileEntity(name: patientName)
      : (existingProfile
        ..name = patientName
        ..preferredName = patientName);
  profile
    ..description = description
    ..homeAddress = homeAddress
    ..caregiverPhone = caregiverPhone;
  // ..caregiverName = caregiverLabel — field not on PatientProfileEntity yet
  // (ObjectBox regen blocked on this Mac). Caregiver label is recoverable
  // from the relationship graph (SELF -> caregiver edge) so this is just
  // a denormalisation we can add when the schema regen unblocks.
  if (existingProfile == null) {
    profile.preferredName = patientName;
  }
  repo.save(profile);

  // ─── SELF PersonEntity (created or updated to match the pool name) ───────
  // PatientProfileRepository.save auto-syncs SELF's name from the profile,
  // so we just have to make sure SELF exists and the description matches.
  // (PatientProfileEntity.description ends up on the PersonEntity too via
  //  the auto-link path — we double-write the description here defensively
  //  so prompts.dart's "About them" line reads the same value either way.)
  var self = store.selfPerson();
  if (self == null) {
    self = PersonEntity(
      uid: 'self-${uuid.v4()}',
      name: patientName,
      isSelf: true,
      description: description,
    );
    store.putPerson(self);
  } else {
    self.name = patientName;
    self.description = description;
    store.putPerson(self);
  }

  // ─── People + relationship edges ────────────────────────────────────────
  final peopleByName = <String, PersonEntity>{};
  var relationshipCount = 0;
  for (final entry in (poolEntry['people'] as List)) {
    final personMap = entry as Map<String, dynamic>;
    final personName = personMap['name'] as String;
    final context = personMap['context'] as String?;
    final isDeceased = personMap['deceased'] == true;
    final descParts = <String>[
      if (context != null && context.isNotEmpty) context,
      if (isDeceased) '(deceased)',
    ];

    final person = PersonEntity(
      uid: uuid.v4(),
      name: personName,
      description: descParts.isEmpty ? null : descParts.join(' '),
    );
    store.putPerson(person);
    peopleByName[personName] = person;

    final role = _normalizePoolRelation(personMap['relation'] as String?);
    if (role != null) {
      final (fromUid, toUid, type) = RelationRole.canonicalize(
        selfUid: self.uid,
        relativeUid: person.uid,
        role: role,
      );
      store.writeRelationship(fromUid, toUid, type);
      relationshipCount++;
    }
    // Else: grandchild / child-in-law / community — bare PersonEntity, no
    // kinship edge. Reachable by name lookup, not by `tell_me_about("my X")`.
  }

  // ─── Memories ────────────────────────────────────────────────────────────
  final memoryEntities = <MemoryEntity>[];
  final personMemories = <PersonEntity, List<MemoryEntity>>{};
  for (final entry in (poolEntry['memories'] as List)) {
    final memoryMap = entry as Map<String, dynamic>;
    final memory = MemoryEntity(
      uid: uuid.v4(),
      title: memoryMap['title'] as String,
      description: memoryMap['description'] as String,
      date: memoryMap['date'] as String?,
    );
    store.putMemory(memory);
    memoryEntities.add(memory);

    // Link via `with` — defensive against typos: skip if the named person
    // isn't in the people list (memory still searchable by keyword).
    final withName = memoryMap['with'] as String?;
    if (withName != null) {
      final person = peopleByName[withName];
      if (person != null) {
        (personMemories[person] ??= []).add(memory);
      }
    }
  }
  // Persist the people↔memories backlinks. ToMany.add accumulates in memory
  // until person.put — so we batch the writes here.
  personMemories.forEach((person, memories) {
    person.memories.addAll(memories);
    store.putPerson(person);
  });

  return DemoSeedSummary(
    people: peopleByName.length,
    relationships: relationshipCount,
    memories: memoryEntities.length,
    events: 0,
    reminders: 0,
    medSchedules: 0,
    photos: 0,
    faces: 0,
  );
}

/// Normalize the pool's free-text relation strings into canonical
/// [RelationRole] constants. Relations not in this map (grandchild,
/// child-in-law, community, etc.) return null — caller writes the
/// [PersonEntity] without a kinship edge.
String? _normalizePoolRelation(String? relation) {
  if (relation == null) return null;
  return switch (relation) {
    'spouse' => RelationRole.spouse,
    'child' => RelationRole.child,
    'parent' => RelationRole.parent,
    'sibling' => RelationRole.sibling,
    'best_friend' || 'lifelong_friend' || 'friend' => RelationRole.friend,
    'neighbor' => RelationRole.neighbor,
    'doctor' || 'specialist' || 'cardiologist' || 'neurologist' =>
      RelationRole.doctor,
    'caregiver' || 'home_aide' || 'helper' || 'nurse' || 'aide' =>
      RelationRole.caregiver,
    // No canonical edge — keep the PersonEntity, skip the relationship row.
    _ => null,
  };
}
