import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/memory/recall.dart';
import 'package:zekra/models/entities.dart';

import '../objectbox_test_skip.dart';
import '../test_store.dart';

void main() {
  group('pruneExpiredNotes', () {
    late TestStoreHandle handle;

    setUp(() => handle = newTestStore());
    tearDown(() => handle.dispose());

    test('deletes notes whose eventExpires is in the past', () {
      final past = DateTime(2026, 1, 1).toIso8601String();
      final future = DateTime(2099, 1, 1).toIso8601String();

      handle.zekra.putNote(NoteEntity(
        uid: 'n1',
        topic: 'keys',
        content: 'on the counter',
        eventExpires: past,
      ));
      handle.zekra.putNote(NoteEntity(
        uid: 'n2',
        topic: 'keys',
        content: 'on the hook',
        eventExpires: future,
      ));
      handle.zekra.putNote(NoteEntity(
        uid: 'n3',
        topic: 'cat',
        content: 'fed',
      ));

      final pruned = pruneExpiredNotes(
        handle.zekra,
        now: DateTime(2026, 6, 1),
      );

      expect(pruned, 1);
      final remaining = handle.zekra.listNotes().map((n) => n.uid).toSet();
      expect(remaining, {'n2', 'n3'});
    });

    test('second call is a no-op', () {
      handle.zekra.putNote(NoteEntity(
        uid: 'n1',
        topic: 'keys',
        content: 'on the counter',
        eventExpires: DateTime(2026, 1, 1).toIso8601String(),
      ));

      pruneExpiredNotes(handle.zekra, now: DateTime(2026, 6, 1));
      expect(
        pruneExpiredNotes(handle.zekra, now: DateTime(2026, 6, 1)),
        0,
      );
    });

    test('leaves notes with no eventExpires alone', () {
      handle.zekra.putNote(NoteEntity(
        uid: 'n1',
        topic: 'cat',
        content: 'fed',
      ));
      pruneExpiredNotes(handle.zekra, now: DateTime(2099, 1, 1));
      expect(handle.zekra.listNotes(), hasLength(1));
    });
  }, skip: objectBoxSkipReason);
}
