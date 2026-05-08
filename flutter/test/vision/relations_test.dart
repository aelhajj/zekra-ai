import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/models/entities.dart';
import 'package:zekra/models/relation_types.dart';
import 'package:zekra/vision/relations.dart';

import '../objectbox_test_skip.dart';
import '../test_store.dart';

/// Builds a `RelationGraphSnapshot` rooted on a SELF Person, plus helpers
/// to wire atomic edges. We use a real ObjectBox store for fixture creation
/// because `RelationshipEntity.fromPerson`/`toPerson` are `ToOne` references
/// that resolve their `.target.uid` against the active store at read time.
class _Family {
  final TestStoreHandle handle;
  final Map<String, PersonEntity> byUid = {};

  _Family(this.handle);

  PersonEntity self(String name) => _add(name, isSelf: true);
  PersonEntity person(String name) => _add(name);

  PersonEntity _add(String name, {bool isSelf = false}) {
    final uid = '${name.toLowerCase()}_uid';
    final p = PersonEntity(uid: uid, name: name, isSelf: isSelf);
    handle.zekra.putPerson(p);
    byUid[uid] = handle.zekra.getPersonByUid(uid)!;
    return byUid[uid]!;
  }

  void parentOf(PersonEntity parent, PersonEntity child) =>
      handle.zekra.writeRelationship(parent.uid, child.uid, RelationType.parent);
  void spouses(PersonEntity a, PersonEntity b) =>
      handle.zekra.writeRelationship(a.uid, b.uid, RelationType.spouse);
  void siblings(PersonEntity a, PersonEntity b) =>
      handle.zekra.writeRelationship(a.uid, b.uid, RelationType.sibling);
  void doctor(PersonEntity self, PersonEntity doc) =>
      handle.zekra.writeRelationship(self.uid, doc.uid, RelationType.doctor);

  RelationGraphSnapshot snapshot() => handle.zekra.relationGraphSnapshot();
}

void main() {
  group('describeRelationToSelf', () {
    late TestStoreHandle handle;

    setUp(() => handle = newTestStore());
    tearDown(() => handle.dispose());

    test('SELF on SELF returns "you"', () {
      final f = _Family(handle);
      final me = f.self('Amina');
      expect(describeRelationToSelf(me.uid, f.snapshot()), 'you');
    }, skip: objectBoxSkipReason);

    test('spouse', () {
      final f = _Family(handle);
      final me = f.self('Amina');
      final omar = f.person('Omar');
      f.spouses(me, omar);
      expect(describeRelationToSelf(omar.uid, f.snapshot()), 'spouse');
    }, skip: objectBoxSkipReason);

    test('child / parent', () {
      final f = _Family(handle);
      final me = f.self('Amina');
      final sarah = f.person('Sarah');
      final mom = f.person('Mom');
      f.parentOf(me, sarah);
      f.parentOf(mom, me);
      final s = f.snapshot();
      expect(describeRelationToSelf(sarah.uid, s), 'child');
      expect(describeRelationToSelf(mom.uid, s), 'parent');
    }, skip: objectBoxSkipReason);

    test('grandchild / grandparent', () {
      final f = _Family(handle);
      final me = f.self('Amina');
      final sarah = f.person('Sarah');
      final ahmad = f.person('Ahmad');
      final grandma = f.person('Grandma');
      final mom = f.person('Mom');
      f.parentOf(me, sarah);
      f.parentOf(sarah, ahmad);
      f.parentOf(grandma, mom);
      f.parentOf(mom, me);
      final s = f.snapshot();
      expect(describeRelationToSelf(ahmad.uid, s), 'grandchild');
      expect(describeRelationToSelf(grandma.uid, s), 'grandparent');
    }, skip: objectBoxSkipReason);

    test('child-in-law (son-in-law / daughter-in-law)', () {
      final f = _Family(handle);
      final me = f.self('Amina');
      final sarah = f.person('Sarah');
      final mike = f.person('Mike');
      f.parentOf(me, sarah);
      f.spouses(sarah, mike);
      expect(describeRelationToSelf(mike.uid, f.snapshot()), 'child-in-law');
    }, skip: objectBoxSkipReason);

    test('parent-in-law', () {
      final f = _Family(handle);
      final me = f.self('Amina');
      final omar = f.person('Omar');
      final omarsMom = f.person('Yasmine');
      f.spouses(me, omar);
      f.parentOf(omarsMom, omar);
      expect(describeRelationToSelf(omarsMom.uid, f.snapshot()), 'parent-in-law');
    }, skip: objectBoxSkipReason);

    test('sibling-in-law via spouse-of-spouse-sibling', () {
      final f = _Family(handle);
      final me = f.self('Amina');
      final omar = f.person('Omar');
      final omarsBrother = f.person('Karim');
      f.spouses(me, omar);
      f.siblings(omar, omarsBrother);
      expect(describeRelationToSelf(omarsBrother.uid, f.snapshot()), 'sibling-in-law');
    }, skip: objectBoxSkipReason);

    test('aunt/uncle (parent\'s sibling)', () {
      final f = _Family(handle);
      final me = f.self('Amina');
      final mom = f.person('Mom');
      final aunt = f.person('Layla');
      f.parentOf(mom, me);
      f.siblings(mom, aunt);
      expect(describeRelationToSelf(aunt.uid, f.snapshot()), 'aunt/uncle');
    }, skip: objectBoxSkipReason);

    test('niece/nephew (sibling\'s child)', () {
      final f = _Family(handle);
      final me = f.self('Amina');
      final brother = f.person('Tariq');
      final nephew = f.person('Hassan');
      f.siblings(me, brother);
      f.parentOf(brother, nephew);
      expect(describeRelationToSelf(nephew.uid, f.snapshot()), 'niece/nephew');
    }, skip: objectBoxSkipReason);

    test('non-kin doctor returns the tag verbatim', () {
      final f = _Family(handle);
      final me = f.self('Amina');
      final doc = f.person('Dr. Samir');
      f.doctor(me, doc);
      expect(describeRelationToSelf(doc.uid, f.snapshot()), 'doctor');
    }, skip: objectBoxSkipReason);

    test('unknown person returns "unknown"', () {
      final f = _Family(handle);
      f.self('Amina');
      expect(describeRelationToSelf('does_not_exist', f.snapshot()), 'unknown');
    }, skip: objectBoxSkipReason);

    test('composeNarrativeRelation prefixes "your"', () {
      final f = _Family(handle);
      final me = f.self('Amina');
      final omar = f.person('Omar');
      f.spouses(me, omar);
      expect(composeNarrativeRelation(omar.uid, f.snapshot()), 'your spouse');
    }, skip: objectBoxSkipReason);
  });
}
