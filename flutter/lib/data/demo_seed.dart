import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/entities.dart';
import '../models/relation_types.dart';
import '../objectbox.g.dart';
import '../vision/face_embedder.dart';
import 'patient_profile_repository.dart';
import 'seed_photos.dart';
import 'zekra_store.dart';

/// Loads a small example family into ObjectBox for fresh installs. Reads
/// reference photos from `assets/seed_family/<name>/`. Refuses to run if any
/// non-SELF Person already exists.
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
  final helen = PersonEntity(
    uid: uuid.v4(),
    name: 'Helen',
    description: 'Your mother. Kept the family together for sixty years.',
    gender: 'female',
  );
  final edward = PersonEntity(
    uid: uuid.v4(),
    name: 'Edward',
    description: 'Your father. Worked the rail line out of Sudbury.',
    gender: 'male',
  );
  final james = PersonEntity(
    uid: uuid.v4(),
    name: 'James',
    description: 'Your older brother. Lives in Halifax with his boat.',
    gender: 'male',
  );
  final margaret = PersonEntity(
    uid: uuid.v4(),
    name: 'Margaret',
    description: 'Your younger sister. Schoolteacher in Toronto.',
    gender: 'female',
  );
  final william = PersonEntity(
    uid: uuid.v4(),
    name: 'William',
    description: 'Your younger brother. Engineer in Calgary.',
    gender: 'male',
  );
  final robert = PersonEntity(
    uid: uuid.v4(),
    name: 'Robert',
    description: 'Your husband. You met at McGill in 1968.',
    gender: 'male',
  );
  final catherine = PersonEntity(
    uid: uuid.v4(),
    name: 'Catherine',
    description: 'Your daughter. Lives nearby, visits often, brings the kids.',
    gender: 'female',
  );
  final david = PersonEntity(
    uid: uuid.v4(),
    name: 'David',
    description: "Catherine's husband. Loves cooking and old films.",
    gender: 'male',
  );
  final drMacKenzie = PersonEntity(
    uid: uuid.v4(),
    name: 'Dr. MacKenzie',
    description: 'Your family doctor for the past twelve years.',
  );

  onProgress?.call('Writing people, memories, events…');
  final everyone = [
    helen, edward, james, margaret, william,
    robert, catherine, david, drMacKenzie,
  ];
  for (final p in everyone) {
    store.putPerson(p);
  }

  // ─── Relationships ───────────────────────────────────────────────────────
  for (final parent in [helen, edward]) {
    for (final child in [self, james, margaret, william]) {
      store.writeRelationship(parent.uid, child.uid, RelationType.parent);
    }
  }
  store.writeRelationship(self.uid, robert.uid, RelationType.spouse);
  store.writeRelationship(self.uid, catherine.uid, RelationType.parent);
  store.writeRelationship(catherine.uid, david.uid, RelationType.spouse);
  store.writeRelationship(self.uid, drMacKenzie.uid, RelationType.doctor);

  // ─── Memories ────────────────────────────────────────────────────────────
  final memWedding = MemoryEntity(
    uid: uuid.v4(),
    title: "Catherine's wedding, 1995",
    description:
        'An autumn afternoon at the lake in Muskoka. David wore the cream '
        'suit, Catherine carried wildflowers. You danced with Robert under '
        'the maples turning red.',
    date: '1995-09-23',
  );
  final memHoneymoon = MemoryEntity(
    uid: uuid.v4(),
    title: 'Honeymoon in Banff, 1972',
    description:
        'You and Robert rode the train west to the Rockies. Lake Louise '
        'turquoise in the morning, elk on the road at dusk, coffee strong '
        'enough to wake the mountains.',
    date: '1972-09-04',
  );
  final memChristmas = MemoryEntity(
    uid: uuid.v4(),
    title: 'Christmas at the cottage, 2014',
    description:
        'The whole family up at the cottage — Catherine and David brought '
        'the new baby, Margaret drove up from Toronto in the snow. You made '
        'the tourtière and the butter tarts came out perfect.',
    date: '2014-12-25',
  );
  for (final m in [memWedding, memHoneymoon, memChristmas]) {
    store.putMemory(m);
  }
  robert.memories.addAll([memWedding, memHoneymoon, memChristmas]);
  catherine.memories.addAll([memWedding, memChristmas]);
  david.memories.add(memWedding);
  margaret.memories.add(memChristmas);
  for (final p in [robert, catherine, david, margaret]) {
    store.putPerson(p);
  }

  // ─── Events today ────────────────────────────────────────────────────────
  final visitWithCatherine = EventEntity(
    uid: uuid.v4(),
    title: 'Catherine is coming over',
    description: 'Afternoon visit, tea on the porch.',
    eventDate: iso(dateOnly.add(const Duration(hours: 15))),
    eventType: 'visit',
  )..person.target = catherine;
  final docAppt = EventEntity(
    uid: uuid.v4(),
    title: 'Check-up with Dr. MacKenzie',
    description: 'Routine appointment.',
    eventDate: iso(dateOnly.add(const Duration(hours: 17, minutes: 30))),
    eventType: 'appointment',
  )..person.target = drMacKenzie;
  for (final e in [visitWithCatherine, docAppt]) {
    store.putEvent(e);
  }

  // ─── Med schedule ───────────────────────────────────────────────────────
  final donepezil = MedScheduleEntity(
    uid: uuid.v4(),
    medication: 'Donepezil',
    dosage: '5 mg',
    timesJson: jsonEncode(['09:00']),
    notes: 'Take with breakfast.',
  );
  store.putMedSchedule(donepezil);

  // ─── Reminders ──────────────────────────────────────────────────────────
  final waterPlants = ReminderEntity(
    uid: uuid.v4(),
    title: 'Water the geraniums on the porch',
  );
  final callMargaret = ReminderEntity(
    uid: uuid.v4(),
    title: 'Call Margaret on Sunday',
    content: 'She calls every Sunday at 11.',
    triggerAt: iso(dateOnly.add(const Duration(days: 1, hours: 11))),
  )..person.target = margaret;
  for (final r in [waterPlants, callMargaret]) {
    store.putReminder(r);
  }

  // ─── Reference photos (optional — folders may be empty) ─────────────────
  var totalPhotos = 0;
  var totalFaces = 0;
  for (final p in everyone) {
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
    people: everyone.length,
    relationships: 12,
    memories: 3,
    events: 2,
    reminders: 2,
    medSchedules: 1,
    photos: totalPhotos,
    faces: totalFaces,
  );
}

/// Wipes the people graph + transient data and re-seeds from a JSON pool
/// entry. Used by the SFT data-gen pipeline to rotate the patient profile
/// per scenario batch. Keeps photos/faces so ArcFace fixtures survive swaps.
/// `poolEntry` schema: see `data/finetune/synthetic/enriched_pool.py`.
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

  // Was wrapped in a single runInTransaction (c55a24d) for atomicity across
  // the pool swap — but bundling 6+ box types into one commit collapsed all
  // the per-type entityChanges emits into a single union event, and the
  // patient screens' broadcast watchers ended up re-emitting one stale
  // snapshot. Looser writes (per-call commits) give per-type emits and the
  // reactive UI refreshes correctly.
  final base = _seedFromPoolEntryInTransaction(
    store: store,
    entry: entry,
    uuid: uuid,
  );

  // Profile photos + memory photos ship as bundled assets. Async: copies
  // bytes from rootBundle → app docs dir → ObjectBox rows. Outside the main
  // txn because rootBundle.load / file IO can't run inside it.
  final assetPhotos = await _attachSeedPoolAssetPhotos(
    store: store,
    entry: entry,
    uuid: uuid,
  );

  return DemoSeedSummary(
    people: base.people,
    relationships: base.relationships,
    memories: base.memories,
    events: base.events,
    reminders: base.reminders,
    medSchedules: base.medSchedules,
    photos: base.photos + assetPhotos.photos,
    faces: base.faces + assetPhotos.faces,
  );
}

/// Copies each `profile_photo` / `photo` asset from the bundle into the app
/// docs dir, writes a [PhotoEntity], and for profile photos also writes a
/// synthetic [FaceDetectionEntity] (no embedding — just enough metadata for
/// avatars and the "set as profile photo" picker to find it).
///
/// Face recognition / ArcFace embedding is intentionally skipped: these are
/// demo-screenshot photos, not faces the patient will be asked to identify.
/// If the embedder is later run over the docs dir, it'll pick these up via
/// the regular ingest path.
Future<({int photos, int faces})> _attachSeedPoolAssetPhotos({
  required ZekraStore store,
  required PoolEntry entry,
  required Uuid uuid,
}) async {
  final hasAny = entry.selfProfilePhotoAsset != null ||
      entry.people.any((p) => p.profilePhotoAsset != null) ||
      entry.memories.any((m) => m.photoAsset != null);
  if (!hasAny) return (photos: 0, faces: 0);

  final docsDir = await getApplicationDocumentsDirectory();
  final destDir = Directory('${docsDir.path}/seed_photos');
  if (!destDir.existsSync()) destDir.createSync(recursive: true);

  var photosCount = 0;
  var facesCount = 0;

  // SELF (patient) profile photo, if shipped.
  final selfAsset = entry.selfProfilePhotoAsset;
  if (selfAsset != null) {
    final self = store.selfPerson();
    if (self != null) {
      final destPath = await _copyAssetToDir('assets/$selfAsset', destDir);
      if (destPath != null) {
        final photo = PhotoEntity(
          uid: uuid.v4(),
          filePath: destPath,
          label: entry.name,
          caption: entry.description,
        );
        store.putPhoto(photo);
        photosCount++;
        final face = FaceDetectionEntity(
          uid: uuid.v4(),
          detectionScore: 1.0,
          thumbnailPath: destPath,
        );
        face.photo.target = photo;
        face.person.target = self;
        store.putFaceDetection(face);
        facesCount++;
        self.primaryFaceUid = face.uid;
        store.putPerson(self);
      }
    }
  }

  for (final pp in entry.people) {
    final asset = pp.profilePhotoAsset;
    if (asset == null) continue;

    final person = store
        .findPeopleByName(pp.name)
        .where((p) => p.name == pp.name)
        .firstOrNull;
    if (person == null) continue;

    final destPath = await _copyAssetToDir('assets/$asset', destDir);
    if (destPath == null) continue;

    final photo = PhotoEntity(
      uid: uuid.v4(),
      filePath: destPath,
      label: pp.name,
      caption: pp.context,
    );
    store.putPhoto(photo);
    photosCount++;

    final face = FaceDetectionEntity(
      uid: uuid.v4(),
      detectionScore: 1.0,
      thumbnailPath: destPath,
    );
    face.photo.target = photo;
    face.person.target = person;
    store.putFaceDetection(face);
    facesCount++;

    person.primaryFaceUid = face.uid;
    store.putPerson(person);
  }

  for (final mm in entry.memories) {
    final asset = mm.photoAsset;
    if (asset == null) continue;

    final memory = store.memoryBox
        .query(MemoryEntity_.title.equals(mm.title))
        .build()
        .findFirst();
    if (memory == null) continue;

    final destPath = await _copyAssetToDir('assets/$asset', destDir);
    if (destPath == null) continue;

    final photo = PhotoEntity(
      uid: uuid.v4(),
      filePath: destPath,
      label: mm.title,
      caption: mm.description,
      dateTaken: mm.date,
    );
    store.putPhoto(photo);
    photosCount++;

    memory.photo.target = photo;
    store.putMemory(memory);
  }

  return (photos: photosCount, faces: facesCount);
}

Future<String?> _copyAssetToDir(String assetPath, Directory destDir) async {
  try {
    final bytes = await rootBundle.load(assetPath);
    final fileName = assetPath.split('/').last;
    final destFile = File('${destDir.path}/$fileName');
    await destFile.writeAsBytes(
      bytes.buffer.asUint8List(),
      flush: true,
    );
    return destFile.path;
  } catch (e) {
    debugPrint('seed-photos: failed to copy $assetPath: $e');
    return null;
  }
}

DemoSeedSummary _seedFromPoolEntryInTransaction({
  required ZekraStore store,
  required PoolEntry entry,
  required Uuid uuid,
}) {
  // ─── Wipe transient graph ────────────────────────────────────────────────
  // Pool entries now carry their own med_schedules / reminders / events_today,
  // so we wipe meds too. Photos/faces are KEPT so the ArcFace embedder rows
  // stay valid across pool swaps.
  store.personBox.query(PersonEntity_.isSelf.equals(false)).build().remove();
  store.memoryBox.removeAll();
  store.eventBox.removeAll();
  store.relationshipBox.removeAll();
  store.reminderBox.removeAll();
  store.noteBox.removeAll();
  store.medLogBox.removeAll();
  store.medScheduleBox.removeAll();

  // ─── Patient profile ─────────────────────────────────────────────────────
  final repo = PatientProfileRepository(store);
  final existingProfile = repo.get();
  final profile = existingProfile ?? PatientProfileEntity(name: entry.name);
  // Pool entries store `caregiver` as a narrative label ("daughter Sofía"),
  // but `PatientProfileEntity.caregiverName` doubles as the row that
  // `PatientProfileRepository._upsertCaregiverPerson` auto-creates a Person
  // from. Save the profile with caregiverName empty so the upsert skips;
  // the people loop below already creates the real caregiver. The bare
  // caregiver name + edge get written after the loop.
  final seededNames = entry.people.map((p) => p.name).toSet();
  String caregiverName = entry.caregiverLabel.trim();
  final parts = caregiverName.split(RegExp(r'\s+'));
  if (parts.length >= 2 && seededNames.contains(parts.sublist(1).join(' '))) {
    caregiverName = parts.sublist(1).join(' ');
  }
  profile
    ..name = entry.name
    ..preferredName = entry.name
    ..description = entry.description
    ..homeAddress = entry.homeAddress
    ..caregiverPhone = entry.caregiverPhone
    ..caregiverName = '';
  repo.save(profile);

  // ─── SELF PersonEntity ───────────────────────────────────────────────────
  // repo.save syncs name; we double-write description so prompts.dart reads
  // it from either the profile or the SELF Person.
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
  // Two-pass: first write all direct kin so children/parents/spouses/
  // siblings exist as bridges; then resolve extended kin (grandchild,
  // niece, in-laws, etc.) by linking through those bridges.
  final extendedKin = <(PersonEntity, String)>[]; // (person, bridge tag)
  final firstChildOfSelf = <PersonEntity>[];
  final firstParentOfSelf = <PersonEntity>[];
  final firstSiblingOfSelf = <PersonEntity>[];
  PersonEntity? spouseOfSelf;
  var relationshipCount = 0;

  for (final pp in entry.people) {
    final descParts = <String>[
      if (pp.context.isNotEmpty) pp.context,
      if (pp.deceased) '(deceased)',
    ];

    final normalized = _normalizePoolRelation(pp.relation);

    final person = PersonEntity(
      uid: uuid.v4(),
      name: pp.name,
      description: descParts.isEmpty ? null : descParts.join(' '),
      gender: normalized?.gender,
    );
    store.putPerson(person);
    peopleByName[pp.name] = person;

    final role = normalized?.role;
    if (role != null) {
      final (fromUid, toUid, type) = RelationRole.canonicalize(
        selfUid: self.uid,
        relativeUid: person.uid,
        role: role,
      );
      store.writeRelationship(fromUid, toUid, type);
      relationshipCount++;
      // Remember bridges for the second pass.
      switch (role) {
        case RelationRole.child:
          firstChildOfSelf.add(person);
        case RelationRole.parent:
          firstParentOfSelf.add(person);
        case RelationRole.sibling:
          firstSiblingOfSelf.add(person);
        case RelationRole.spouse:
          spouseOfSelf ??= person;
        default:
          // Non-kin roles (doctor / friend / neighbor / caregiver) have no
          // bridge — the SELF→Person edge above is the full story.
          break;
      }
    } else if (normalized?.bridge != null) {
      extendedKin.add((person, normalized!.bridge!));
    }
    // Else: pet / unmapped — bare PersonEntity.
  }

  // ─── Second pass: link extended kin through a bridge person ─────────────
  void link(String fromUid, String toUid, String role) {
    final (a, b, type) =
        RelationRole.canonicalize(selfUid: fromUid, relativeUid: toUid, role: role);
    store.writeRelationship(a, b, type);
    relationshipCount++;
  }

  for (final (person, bridge) in extendedKin) {
    switch (bridge) {
      case 'grandchild':
        // Attach under the first child of SELF.
        if (firstChildOfSelf.isNotEmpty) {
          link(firstChildOfSelf.first.uid, person.uid, RelationRole.child);
        }
      case 'child-in-law':
        // Spouse of the first child of SELF.
        if (firstChildOfSelf.isNotEmpty) {
          link(firstChildOfSelf.first.uid, person.uid, RelationRole.spouse);
        }
      case 'grandparent':
        // Parent of a parent of SELF.
        if (firstParentOfSelf.isNotEmpty) {
          link(firstParentOfSelf.first.uid, person.uid, RelationRole.parent);
        }
      case 'aunt-uncle':
        // Sibling of a parent of SELF.
        if (firstParentOfSelf.isNotEmpty) {
          link(firstParentOfSelf.first.uid, person.uid, RelationRole.sibling);
        }
      case 'niece-nephew':
        // Child of a sibling of SELF.
        if (firstSiblingOfSelf.isNotEmpty) {
          link(firstSiblingOfSelf.first.uid, person.uid, RelationRole.child);
        }
      case 'parent-in-law':
        // Parent of SELF's spouse.
        if (spouseOfSelf != null) {
          link(spouseOfSelf.uid, person.uid, RelationRole.parent);
        }
      case 'sibling-in-law':
        // Sibling of SELF's spouse.
        if (spouseOfSelf != null) {
          link(spouseOfSelf.uid, person.uid, RelationRole.sibling);
        }
    }
  }

  // ─── Caregiver linkage (deferred to after people creation) ───────────────
  // Now that the people graph exists, restore the caregiver name on the
  // profile and write the caregiver(SELF, them) edge — both pointing at the
  // existing PersonEntity we just created instead of spawning a duplicate.
  if (caregiverName.isNotEmpty) {
    final caregiver = peopleByName[caregiverName];
    if (caregiver != null) {
      profile.caregiverName = caregiverName;
      store.patientProfileBox.put(profile);
      store.writeRelationship(self.uid, caregiver.uid, RelationType.caregiver);
      relationshipCount++;
    }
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

  // ─── Med schedules ───────────────────────────────────────────────────────
  for (final mm in entry.medSchedules) {
    store.putMedSchedule(MedScheduleEntity(
      uid: uuid.v4(),
      medication: mm.medication,
      dosage: mm.dosage,
      timesJson: jsonEncode(mm.times),
      notes: mm.notes,
    ));
  }

  // ─── Reminders (trigger_in_hours interpreted as offset from now) ─────────
  final now = DateTime.now();
  for (final rr in entry.reminders) {
    final triggerAt = rr.triggerInHours == null
        ? ''
        : now.add(Duration(minutes: (rr.triggerInHours! * 60).round()))
            .toIso8601String();
    final reminder = ReminderEntity(
      uid: uuid.v4(),
      title: rr.title,
      content: rr.content,
      triggerAt: triggerAt,
    );
    if (rr.withPerson != null) {
      final person = peopleByName[rr.withPerson];
      if (person != null) reminder.person.target = person;
    }
    store.putReminder(reminder);
  }

  // ─── Events today (hours_from_now interpreted as offset from now) ────────
  for (final ee in entry.eventsToday) {
    final eventDate = ee.hoursFromNow == null
        ? now.toIso8601String()
        : now.add(Duration(minutes: (ee.hoursFromNow! * 60).round()))
            .toIso8601String();
    final event = EventEntity(
      uid: uuid.v4(),
      title: ee.title,
      description: ee.description,
      eventDate: eventDate,
      eventType: ee.type,
    );
    if (ee.withPerson != null) {
      final person = peopleByName[ee.withPerson];
      if (person != null) event.person.target = person;
    }
    store.putEvent(event);
  }

  return DemoSeedSummary(
    people: peopleByName.length,
    relationships: relationshipCount,
    memories: memoryEntities.length,
    events: entry.eventsToday.length,
    reminders: entry.reminders.length,
    medSchedules: entry.medSchedules.length,
    photos: 0,
    faces: 0,
  );
}

/// Convenience: read `assets/seed_pool.json` and seed the entry with the
/// given `name`. Throws [DemoSeedRefused] if the entry isn't present.
Future<DemoSeedSummary> seedFromPoolAsset({
  required ZekraStore store,
  required String name,
}) async {
  final raw = await rootBundle.loadString('assets/seed_pool.json');
  final pool = jsonDecode(raw) as Map<String, dynamic>;
  final entry = pool[name];
  if (entry == null) {
    throw DemoSeedRefused(
      'Pool entry "$name" not found in assets/seed_pool.json. '
      'Available: ${pool.keys.join(", ")}.',
    );
  }
  return seedFromPoolEntry(
    store: store,
    poolEntry: entry as Map<String, dynamic>,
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
  /// Bundled-asset path for the patient's (SELF) avatar. Null when the entry
  /// ships no SELF profile photo.
  final String? selfProfilePhotoAsset;
  final List<PoolPerson> people;
  final List<PoolMemory> memories;
  final List<PoolMedSchedule> medSchedules;
  final List<PoolReminder> reminders;
  final List<PoolEvent> eventsToday;

  const PoolEntry({
    required this.name,
    required this.description,
    required this.homeAddress,
    required this.caregiverPhone,
    required this.caregiverLabel,
    required this.selfProfilePhotoAsset,
    required this.people,
    required this.memories,
    required this.medSchedules,
    required this.reminders,
    required this.eventsToday,
  });

  factory PoolEntry.fromJson(Map<String, dynamic> json) {
    return PoolEntry(
      name: json['name'] as String,
      description: _str(json, 'description'),
      homeAddress: _str(json, 'home_address'),
      caregiverPhone: _str(json, 'caregiver_phone'),
      caregiverLabel: _str(json, 'caregiver'),
      selfProfilePhotoAsset: json['profile_photo'] as String?,
      people: ((json['people'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(PoolPerson.fromJson)
          .toList(),
      memories: ((json['memories'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(PoolMemory.fromJson)
          .toList(),
      medSchedules: ((json['med_schedules'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(PoolMedSchedule.fromJson)
          .toList(),
      reminders: ((json['reminders'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(PoolReminder.fromJson)
          .toList(),
      eventsToday: ((json['events_today'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(PoolEvent.fromJson)
          .toList(),
    );
  }
}

class PoolMedSchedule {
  final String medication;
  final String dosage;
  final List<String> times;
  final String notes;

  const PoolMedSchedule({
    required this.medication,
    required this.dosage,
    required this.times,
    required this.notes,
  });

  factory PoolMedSchedule.fromJson(Map<String, dynamic> json) {
    return PoolMedSchedule(
      medication: json['medication'] as String,
      dosage: _str(json, 'dosage'),
      times: ((json['times'] as List?) ?? const []).cast<String>(),
      notes: _str(json, 'notes'),
    );
  }
}

class PoolReminder {
  final String title;
  final String content;
  final num? triggerInHours;
  final String? withPerson;

  const PoolReminder({
    required this.title,
    required this.content,
    required this.triggerInHours,
    required this.withPerson,
  });

  factory PoolReminder.fromJson(Map<String, dynamic> json) {
    return PoolReminder(
      title: json['title'] as String,
      content: _str(json, 'content'),
      triggerInHours: json['trigger_in_hours'] as num?,
      withPerson: json['with'] as String?,
    );
  }
}

class PoolEvent {
  final String title;
  final String description;
  final num? hoursFromNow;
  final String type;
  final String? withPerson;

  const PoolEvent({
    required this.title,
    required this.description,
    required this.hoursFromNow,
    required this.type,
    required this.withPerson,
  });

  factory PoolEvent.fromJson(Map<String, dynamic> json) {
    return PoolEvent(
      title: json['title'] as String,
      description: _str(json, 'description'),
      hoursFromNow: json['hours_from_now'] as num?,
      type: _str(json, 'type'),
      withPerson: json['with'] as String?,
    );
  }
}

class PoolPerson {
  final String name;
  final String? relation;
  final String context;
  final bool deceased;

  /// Bundled-asset path (under `flutter/assets/`) to pin as this person's
  /// avatar at seed time. Null when the entry has no profile photo bound.
  final String? profilePhotoAsset;

  const PoolPerson({
    required this.name,
    required this.relation,
    required this.context,
    required this.deceased,
    required this.profilePhotoAsset,
  });

  factory PoolPerson.fromJson(Map<String, dynamic> json) {
    return PoolPerson(
      name: json['name'] as String,
      relation: json['relation'] as String?,
      context: _str(json, 'context'),
      deceased: json['deceased'] == true,
      profilePhotoAsset: json['profile_photo'] as String?,
    );
  }
}

class PoolMemory {
  final String title;
  final String description;
  final String? date;
  final String? withPerson;

  /// Bundled-asset path (under `flutter/assets/`) attached to the memory at
  /// seed time. Null when the entry ships no memory photo.
  final String? photoAsset;

  const PoolMemory({
    required this.title,
    required this.description,
    required this.date,
    required this.withPerson,
    required this.photoAsset,
  });

  factory PoolMemory.fromJson(Map<String, dynamic> json) {
    return PoolMemory(
      title: json['title'] as String,
      description: json['description'] as String,
      date: json['date'] as String?,
      withPerson: json['with'] as String?,
      photoAsset: json['photo'] as String?,
    );
  }
}

String _str(Map<String, dynamic> json, String key) =>
    (json[key] as String?) ?? '';

/// Normalized seed-pool relation: either a direct `role` edge from SELF, or
/// a `bridge` tag the second pass resolves via an intermediate kin.
class _NormalizedRelation {
  final String? role;
  final String? bridge; // 'grandchild', 'child-in-law', 'grandparent',
                        // 'aunt-uncle', 'niece-nephew', 'parent-in-law',
                        // 'sibling-in-law'
  final String? gender; // 'female' | 'male' | null
  const _NormalizedRelation({this.role, this.bridge, this.gender});
}

const _female = 'female';
const _male = 'male';

_NormalizedRelation? _normalizePoolRelation(String? relation) {
  if (relation == null) return null;
  return switch (relation) {
    // ─── Direct kin (write SELF↔Person edge) ─────────────────────────────
    'spouse' || 'partner' || 'ex-spouse' || 'ex-partner' =>
      const _NormalizedRelation(role: RelationRole.spouse),
    'wife' =>
      const _NormalizedRelation(role: RelationRole.spouse, gender: _female),
    'husband' =>
      const _NormalizedRelation(role: RelationRole.spouse, gender: _male),

    'child' || 'stepchild' =>
      const _NormalizedRelation(role: RelationRole.child),
    'daughter' || 'goddaughter' =>
      const _NormalizedRelation(role: RelationRole.child, gender: _female),
    'son' =>
      const _NormalizedRelation(role: RelationRole.child, gender: _male),

    'parent' || 'godparent' =>
      const _NormalizedRelation(role: RelationRole.parent),
    'mother' =>
      const _NormalizedRelation(role: RelationRole.parent, gender: _female),
    'father' =>
      const _NormalizedRelation(role: RelationRole.parent, gender: _male),

    'sibling' || 'foster_sibling' || 'chosen_family' =>
      const _NormalizedRelation(role: RelationRole.sibling),
    'sister' =>
      const _NormalizedRelation(role: RelationRole.sibling, gender: _female),
    'brother' =>
      const _NormalizedRelation(role: RelationRole.sibling, gender: _male),

    // ─── Non-kin (write SELF→Person edge of the given role) ──────────────
    'best_friend' || 'lifelong_friend' || 'friend' || 'community' ||
    'church' || 'spiritual_teacher' || 'regular' || 'colleague' ||
    'boss' || 'client' || 'patient' =>
      const _NormalizedRelation(role: RelationRole.friend),
    'neighbor' => const _NormalizedRelation(role: RelationRole.neighbor),
    'doctor' || 'specialist' || 'cardiologist' || 'neurologist' =>
      const _NormalizedRelation(role: RelationRole.doctor),
    'caregiver' || 'home_aide' || 'helper' || 'nurse' || 'aide' =>
      const _NormalizedRelation(role: RelationRole.caregiver),

    // ─── Extended kin (second pass: link via a bridge person) ────────────
    'grandchild' || 'godchild' || 'grandchild-in-law' =>
      const _NormalizedRelation(bridge: 'grandchild'),
    'granddaughter' || 'grand-daughter-in-law' =>
      const _NormalizedRelation(bridge: 'grandchild', gender: _female),
    'grandson' || 'godson-in-law' =>
      const _NormalizedRelation(bridge: 'grandchild', gender: _male),

    'great-grandchild' =>
      const _NormalizedRelation(bridge: 'grandchild'),

    'child-in-law' => const _NormalizedRelation(bridge: 'child-in-law'),
    'daughter-in-law' =>
      const _NormalizedRelation(bridge: 'child-in-law', gender: _female),
    'son-in-law' =>
      const _NormalizedRelation(bridge: 'child-in-law', gender: _male),

    'grandparent' => const _NormalizedRelation(bridge: 'grandparent'),

    'aunt' =>
      const _NormalizedRelation(bridge: 'aunt-uncle', gender: _female),
    'uncle' =>
      const _NormalizedRelation(bridge: 'aunt-uncle', gender: _male),

    'niece' || 'great-niece' =>
      const _NormalizedRelation(bridge: 'niece-nephew', gender: _female),
    'nephew' || 'great-nephew' || 'nephew-in-law' =>
      const _NormalizedRelation(bridge: 'niece-nephew', gender: _male),
    'great-niece-nephew' || 'niece-in-law' =>
      const _NormalizedRelation(bridge: 'niece-nephew'),

    'parent-in-law' => const _NormalizedRelation(bridge: 'parent-in-law'),
    'in-law' => const _NormalizedRelation(bridge: 'sibling-in-law'),
    'sibling-in-law' =>
      const _NormalizedRelation(bridge: 'sibling-in-law'),
    'extended_family' || 'family' =>
      const _NormalizedRelation(bridge: 'sibling-in-law'),

    // Pets intentionally excluded — kept as bare PersonEntity.
    _ => null,
  };
}
