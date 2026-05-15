import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/data/patient_profile_repository.dart';
import 'package:zekra/models/entities.dart';
import 'package:zekra/models/relation_types.dart';

import '../objectbox_test_skip.dart';
import '../test_store.dart';

void main() {
  group('PatientProfileRepository', () {
    late TestStoreHandle handle;
    late PatientProfileRepository repo;

    setUp(() {
      handle = newTestStore();
      repo = PatientProfileRepository(handle.zekra);
    });

    tearDown(() => handle.dispose());

    test('returns null on a fresh install', () {
      expect(repo.get(), isNull);
    });

    test('save then get round-trips all fields', () {
      final profile = PatientProfileEntity(
        name: 'Mary Smith',
        preferredName: 'Mom',
        dateOfBirth: '1948-06-12',
        description: 'Retired teacher, two daughters',
        homeAddress: '12 Oak Lane, Boston',
        emergencyContactName: 'Sarah',
        emergencyContactPhone: '+1-555-0101',
        emergencyContactRelationship: 'daughter',
        caregiverPhone: '+1-555-0102',
      );
      repo.save(profile);

      final loaded = repo.get();
      expect(loaded, isNotNull);
      expect(loaded!.name, 'Mary Smith');
      expect(loaded.preferredName, 'Mom');
      expect(loaded.dateOfBirth, '1948-06-12');
      expect(loaded.description, 'Retired teacher, two daughters');
      expect(loaded.homeAddress, '12 Oak Lane, Boston');
      expect(loaded.emergencyContactName, 'Sarah');
      expect(loaded.emergencyContactPhone, '+1-555-0101');
      expect(loaded.emergencyContactRelationship, 'daughter');
      expect(loaded.caregiverPhone, '+1-555-0102');
    });

    test('save replaces the existing row instead of appending', () {
      repo.save(PatientProfileEntity(name: 'A'));
      repo.save(PatientProfileEntity(name: 'B'));
      repo.save(PatientProfileEntity(name: 'C'));
      expect(handle.zekra.patientProfileBox.count(), 1);
      expect(repo.get()!.name, 'C');
    });

    test('first save creates a SELF Person mirroring the profile', () {
      repo.save(PatientProfileEntity(
        name: 'Mary Smith',
        preferredName: 'Mom',
        dateOfBirth: '1948-06-12',
      ));
      final self = handle.zekra.selfPerson();
      expect(self, isNotNull);
      // preferredName wins over legal name when populated.
      expect(self!.name, 'Mom');
      expect(self.dateOfBirth, '1948-06-12');
      expect(self.isSelf, isTrue);
    });

    test('subsequent save updates the SELF Person in place — no duplicate', () {
      repo.save(PatientProfileEntity(name: 'Mary Smith', preferredName: 'Mom'));
      repo.save(PatientProfileEntity(name: 'Mary Smith', preferredName: 'Grandma'));

      final selves = handle.zekra
          .listPeople()
          .where((p) => p.isSelf)
          .toList();
      expect(selves, hasLength(1));
      expect(selves.single.name, 'Grandma');
    });

    test('save falls back to legal name when preferredName is empty', () {
      repo.save(PatientProfileEntity(name: 'Mary Smith'));
      expect(handle.zekra.selfPerson()!.name, 'Mary Smith');
    });

    test('caregiverName creates a Person + caregiver edge from SELF', () {
      repo.save(PatientProfileEntity(
        name: 'Mary Smith',
        caregiverName: 'Sarah',
        caregiverPhone: '+1-555-0102',
      ));

      final caregiver = handle.zekra
          .findPeopleByName('Sarah')
          .firstWhere((p) => p.name == 'Sarah');
      expect(caregiver.isSelf, isFalse);

      final self = handle.zekra.selfPerson()!;
      final edges = handle.zekra.relationshipsForPerson(self.uid);
      final caregiverEdge = edges.firstWhere(
        (e) => e.relationType == RelationType.caregiver,
      );
      expect(caregiverEdge.fromPerson.target?.uid, self.uid);
      expect(caregiverEdge.toPerson.target?.uid, caregiver.uid);
    });

    test('empty caregiverName skips Person + edge creation', () {
      repo.save(PatientProfileEntity(name: 'Mary Smith'));
      final self = handle.zekra.selfPerson()!;
      final edges = handle.zekra.relationshipsForPerson(self.uid);
      expect(
        edges.where((e) => e.relationType == RelationType.caregiver),
        isEmpty,
      );
    });

    test('caregiver rename updates Person in place — no duplicate row', () {
      repo.save(PatientProfileEntity(
        name: 'Mary Smith',
        caregiverName: 'Sarah',
      ));
      repo.save(PatientProfileEntity(
        name: 'Mary Smith',
        caregiverName: 'Sara',
      ));

      // Lookup by either old or new name — only the renamed row exists.
      expect(handle.zekra.findPeopleByName('Sarah'), isEmpty);
      final renamed = handle.zekra.findPeopleByName('Sara');
      expect(renamed, hasLength(1));
      expect(renamed.single.name, 'Sara');

      // Single caregiver edge — `writeRelationship` dedups.
      final self = handle.zekra.selfPerson()!;
      final caregiverEdges = handle.zekra
          .relationshipsForPerson(self.uid)
          .where((e) => e.relationType == RelationType.caregiver);
      expect(caregiverEdges, hasLength(1));
    });

    test('caregiver re-save is idempotent — no duplicate Person or edge', () {
      repo.save(PatientProfileEntity(
        name: 'Mary Smith',
        caregiverName: 'Sarah',
      ));
      repo.save(PatientProfileEntity(
        name: 'Mary Smith',
        caregiverName: 'Sarah',
      ));

      expect(handle.zekra.findPeopleByName('Sarah'), hasLength(1));
      final self = handle.zekra.selfPerson()!;
      final caregiverEdges = handle.zekra
          .relationshipsForPerson(self.uid)
          .where((e) => e.relationType == RelationType.caregiver);
      expect(caregiverEdges, hasLength(1));
    });
  }, skip: objectBoxSkipReason);
}
