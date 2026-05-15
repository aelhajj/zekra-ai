import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/models/entities.dart';
import 'package:zekra/models/relation_types.dart';

import '../objectbox_test_skip.dart';
import '../test_store.dart';

void main() {
  group('ZekraStore.writeRelationship', () {
    late TestStoreHandle handle;

    setUp(() {
      handle = newTestStore();
      handle.zekra.putPerson(PersonEntity(uid: 'a', name: 'A'));
      handle.zekra.putPerson(PersonEntity(uid: 'b', name: 'B'));
    });

    tearDown(() => handle.dispose());

    test('parent stores one row; child direction is derived', () {
      handle.zekra.writeRelationship('a', 'b', RelationType.parent);
      expect(handle.zekra.listRelationships(), hasLength(1));
      expect(handle.zekra.childrenOf('a').map((p) => p.uid), ['b']);
      expect(handle.zekra.parentsOf('b').map((p) => p.uid), ['a']);
    }, skip: objectBoxSkipReason);

    test('spouse stores both directions for symmetric query', () {
      handle.zekra.writeRelationship('a', 'b', RelationType.spouse);
      expect(handle.zekra.listRelationships(), hasLength(2));
      expect(handle.zekra.spousesOf('a').map((p) => p.uid), ['b']);
      expect(handle.zekra.spousesOf('b').map((p) => p.uid), ['a']);
    }, skip: objectBoxSkipReason);

    test('sibling stores both directions for symmetric query', () {
      handle.zekra.writeRelationship('a', 'b', RelationType.sibling);
      expect(handle.zekra.listRelationships(), hasLength(2));
      expect(handle.zekra.siblingsOf('a').map((p) => p.uid), ['b']);
      expect(handle.zekra.siblingsOf('b').map((p) => p.uid), ['a']);
    }, skip: objectBoxSkipReason);

    test('sibling closure: brother of my sister is also my brother', () {
      handle.zekra.putPerson(PersonEntity(uid: 'c', name: 'C'));
      handle.zekra.writeRelationship('a', 'b', RelationType.sibling);
      handle.zekra.writeRelationship('b', 'c', RelationType.sibling);
      expect(
        handle.zekra.siblingsOf('a').map((p) => p.uid).toSet(),
        {'b', 'c'},
      );
      expect(
        handle.zekra.siblingsOf('c').map((p) => p.uid).toSet(),
        {'a', 'b'},
      );
    }, skip: objectBoxSkipReason);

    test('sibling closure unions two pre-existing groups', () {
      handle.zekra.putPerson(PersonEntity(uid: 'c', name: 'C'));
      handle.zekra.putPerson(PersonEntity(uid: 'd', name: 'D'));
      handle.zekra.writeRelationship('a', 'b', RelationType.sibling);
      handle.zekra.writeRelationship('c', 'd', RelationType.sibling);
      handle.zekra.writeRelationship('b', 'c', RelationType.sibling);
      for (final uid in ['a', 'b', 'c', 'd']) {
        expect(
          handle.zekra.siblingsOf(uid).map((p) => p.uid).toSet(),
          {'a', 'b', 'c', 'd'}..remove(uid),
          reason: 'siblingsOf($uid) should be the rest of the group',
        );
      }
    }, skip: objectBoxSkipReason);

    test('writing the same parent edge twice is idempotent', () {
      final id1 = handle.zekra.writeRelationship('a', 'b', RelationType.parent);
      final id2 = handle.zekra.writeRelationship('a', 'b', RelationType.parent);
      expect(id1, id2);
      expect(handle.zekra.listRelationships(), hasLength(1));
    }, skip: objectBoxSkipReason);

    test('writing the same spouse edge twice is idempotent — still 2 rows', () {
      handle.zekra.writeRelationship('a', 'b', RelationType.spouse);
      handle.zekra.writeRelationship('a', 'b', RelationType.spouse);
      expect(handle.zekra.listRelationships(), hasLength(2));
    }, skip: objectBoxSkipReason);

    test('rejects unknown relation type', () {
      expect(
        () => handle.zekra.writeRelationship('a', 'b', 'cousin'),
        throwsArgumentError,
      );
    }, skip: objectBoxSkipReason);

    test('rejects self-loop', () {
      expect(
        () => handle.zekra.writeRelationship('a', 'a', RelationType.sibling),
        throwsArgumentError,
      );
    }, skip: objectBoxSkipReason);
  });

  group('ZekraStore.deleteRelationship', () {
    late TestStoreHandle handle;

    setUp(() {
      handle = newTestStore();
      handle.zekra.putPerson(PersonEntity(uid: 'a', name: 'A'));
      handle.zekra.putPerson(PersonEntity(uid: 'b', name: 'B'));
    });

    tearDown(() => handle.dispose());

    test('deleting a spouse edge removes both inverse rows', () {
      handle.zekra.writeRelationship('a', 'b', RelationType.spouse);
      final edges = handle.zekra.listRelationships();
      expect(edges, hasLength(2));
      handle.zekra.deleteRelationship(edges.first.obxId);
      expect(handle.zekra.listRelationships(), isEmpty);
    }, skip: objectBoxSkipReason);

    test('deleting a parent edge removes only one row', () {
      handle.zekra.writeRelationship('a', 'b', RelationType.parent);
      final edges = handle.zekra.listRelationships();
      handle.zekra.deleteRelationship(edges.single.obxId);
      expect(handle.zekra.listRelationships(), isEmpty);
    }, skip: objectBoxSkipReason);
  });

  group('ZekraStore.deletePerson cascade', () {
    late TestStoreHandle handle;

    setUp(() {
      handle = newTestStore();
      handle.zekra.putPerson(PersonEntity(uid: 'self', name: 'Me', isSelf: true));
      handle.zekra.putPerson(PersonEntity(uid: 'a', name: 'A'));
      handle.zekra.putPerson(PersonEntity(uid: 'b', name: 'B'));
    });

    tearDown(() => handle.dispose());

    test('removing a Person scrubs every incident relationship row', () {
      handle.zekra.writeRelationship('self', 'a', RelationType.parent);
      handle.zekra.writeRelationship('a', 'b', RelationType.spouse);
      expect(handle.zekra.listRelationships(), hasLength(3));

      handle.zekra.deletePerson('a');

      expect(handle.zekra.listRelationships(), isEmpty);
      expect(handle.zekra.getPersonByUid('a'), isNull);
      expect(handle.zekra.getPersonByUid('self'), isNotNull);
      expect(handle.zekra.getPersonByUid('b'), isNotNull);
    }, skip: objectBoxSkipReason);

    test('refuses to delete the SELF Person', () {
      expect(
        () => handle.zekra.deletePerson('self'),
        throwsStateError,
      );
      expect(handle.zekra.getPersonByUid('self'), isNotNull);
    }, skip: objectBoxSkipReason);
  });

  group('ZekraStore.findPeopleByName filters SELF', () {
    late TestStoreHandle handle;

    setUp(() {
      handle = newTestStore();
      handle.zekra.putPerson(PersonEntity(uid: 'self', name: 'Amina', isSelf: true));
      handle.zekra.putPerson(PersonEntity(uid: 'a', name: 'Amina Al-Hajj'));
    });

    tearDown(() => handle.dispose());

    test('SELF row is never returned by findPeopleByName', () {
      final hits = handle.zekra.findPeopleByName('Amina');
      expect(hits.map((p) => p.uid), ['a']);
    }, skip: objectBoxSkipReason);

    test('selfPerson() returns the SELF row', () {
      expect(handle.zekra.selfPerson()?.uid, 'self');
    }, skip: objectBoxSkipReason);
  });
}
