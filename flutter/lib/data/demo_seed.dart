import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/entities.dart';
import '../models/relation_types.dart';
import '../objectbox.g.dart';
import '../vision/face_embedder.dart';
import 'patient_profile_repository.dart';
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
  // Parse the JSON shape once at the boundary into typed records — every
  // downstream access is then statically checked. Raw `entry as Map<String,
  // dynamic>` access inside the loops was the previous source of "looks fine
  // until a single field is missing in production data" bugs.
  final entry = PoolEntry.fromJson(poolEntry);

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
  final repo = PatientProfileRepository(store);
  final existingProfile = repo.get();
  final profile = existingProfile == null
      ? PatientProfileEntity(name: entry.name)
      : (existingProfile
        ..name = entry.name
        ..preferredName = entry.name);
  profile
    ..description = entry.description
    ..homeAddress = entry.homeAddress
    ..caregiverPhone = entry.caregiverPhone
    ..caregiverName = entry.caregiverLabel;
  if (existingProfile == null) {
    profile.preferredName = entry.name;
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
      name: entry.name,
      isSelf: true,
      description: entry.description,
    );
    store.putPerson(self);
  } else {
    self.name = entry.name;
    self.description = entry.description;
    store.putPerson(self);
  }

  // ─── People + relationship edges ────────────────────────────────────────
  final peopleByName = <String, PersonEntity>{};
  var relationshipCount = 0;
  for (final pp in entry.people) {
    final descParts = <String>[
      if (pp.context.isNotEmpty) pp.context,
      if (pp.deceased) '(deceased)',
    ];

    final person = PersonEntity(
      uid: uuid.v4(),
      name: pp.name,
      description: descParts.isEmpty ? null : descParts.join(' '),
    );
    store.putPerson(person);
    peopleByName[pp.name] = person;

    final role = _normalizePoolRelation(pp.relation);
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
  for (final mm in entry.memories) {
    final memory = MemoryEntity(
      uid: uuid.v4(),
      title: mm.title,
      description: mm.description,
      date: mm.date,
    );
    store.putMemory(memory);
    memoryEntities.add(memory);

    // Link via `with` — defensive against typos: skip if the named person
    // isn't in the people list (memory still searchable by keyword).
    if (mm.withPerson != null) {
      final person = peopleByName[mm.withPerson];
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

/// Typed view of one entry in `data/finetune/synthetic/enriched_pool.py
/// ::ENRICHED[name]`. Built once at the JSON boundary so the seed code
/// doesn't sprinkle `as String?` casts at every field access.
class PoolEntry {
  final String name;
  final String description;
  final String homeAddress;
  final String caregiverPhone;
  final String caregiverLabel;
  final List<PoolPerson> people;
  final List<PoolMemory> memories;

  const PoolEntry({
    required this.name,
    required this.description,
    required this.homeAddress,
    required this.caregiverPhone,
    required this.caregiverLabel,
    required this.people,
    required this.memories,
  });

  factory PoolEntry.fromJson(Map<String, dynamic> json) {
    return PoolEntry(
      name: json['name'] as String,
      description: _str(json, 'description'),
      homeAddress: _str(json, 'home_address'),
      caregiverPhone: _str(json, 'caregiver_phone'),
      caregiverLabel: _str(json, 'caregiver'),
      people: ((json['people'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(PoolPerson.fromJson)
          .toList(),
      memories: ((json['memories'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(PoolMemory.fromJson)
          .toList(),
    );
  }
}

class PoolPerson {
  final String name;
  final String? relation;
  final String context;
  final bool deceased;

  const PoolPerson({
    required this.name,
    required this.relation,
    required this.context,
    required this.deceased,
  });

  factory PoolPerson.fromJson(Map<String, dynamic> json) {
    return PoolPerson(
      name: json['name'] as String,
      relation: json['relation'] as String?,
      context: _str(json, 'context'),
      deceased: json['deceased'] == true,
    );
  }
}

class PoolMemory {
  final String title;
  final String description;
  final String? date;
  final String? withPerson;

  const PoolMemory({
    required this.title,
    required this.description,
    required this.date,
    required this.withPerson,
  });

  factory PoolMemory.fromJson(Map<String, dynamic> json) {
    return PoolMemory(
      title: json['title'] as String,
      description: json['description'] as String,
      date: json['date'] as String?,
      withPerson: json['with'] as String?,
    );
  }
}

String _str(Map<String, dynamic> json, String key) =>
    (json[key] as String?) ?? '';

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
