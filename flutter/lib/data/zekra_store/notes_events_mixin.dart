// ignore_for_file: library_private_types_in_public_api
part of '../zekra_store.dart';

mixin NotesEventsMixin on _ZekraStoreBoxes {
  int putNote(NoteEntity note) => noteBox.put(note);

  List<NoteEntity> notesByTopic(String topic) =>
      noteBox.query(NoteEntity_.topic.equals(topic)).build().find();

  /// Fuzzy: topic contains-or-contained-by [query] first, then Levenshtein
  /// ≤ 2 as a fallback to catch ASR mishears ("wallit"→"wallet",
  /// "redding"→"reading"). Excludes exact matches (callers fall through from
  /// `notesByTopic`). Topics under 3 chars are skipped — short `t` makes
  /// `q.contains(t)` true for nearly every query.
  List<NoteEntity> notesByTopicSubstring(String query) {
    final q = query.toLowerCase();
    if (q.length < 3) return const [];
    final all = noteBox.getAll();
    final substring = all.where((note) {
      final t = note.topic.toLowerCase();
      if (t.length < 3 || t == q) return false;
      return t.contains(q) || q.contains(t);
    }).toList();
    if (substring.isNotEmpty) return substring;

    final maxDistance = q.length <= 3 ? 1 : 2;
    final scored = <(int, NoteEntity)>[];
    for (final note in all) {
      final t = note.topic.toLowerCase();
      if (t.length < 3 || t == q) continue;
      // Match against the closest single token of the topic — multi-word
      // topics ("reading glasses") should be reachable from "redding".
      final tokens = t.split(RegExp(r'[\s_]+'));
      var best = 1 << 30;
      for (final tok in tokens) {
        if (tok.length < 3) continue;
        final d = _levenshtein(q, tok);
        if (d < best) best = d;
      }
      if (best <= maxDistance) scored.add((best, note));
    }
    scored.sort((a, b) => a.$1.compareTo(b.$1));
    return scored.map((s) => s.$2).toList();
  }

  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    var curr = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        curr[j] = [
          curr[j - 1] + 1, prev[j] + 1, prev[j - 1] + cost,
        ].reduce((x, y) => x < y ? x : y);
      }
      final tmp = prev; prev = curr; curr = tmp;
    }
    return prev[b.length];
  }

  List<NoteEntity> listNotes() => noteBox.getAll();

  void deleteNote(int obxId) => noteBox.remove(obxId);

  int putEvent(EventEntity event) => eventBox.put(event);

  /// Upsert by uid — used for Google Calendar sync to avoid duplicate inserts.
  int upsertEvent(EventEntity incoming) {
    final existing = getEventByUid(incoming.uid);
    if (existing != null) {
      existing.title = incoming.title;
      existing.description = incoming.description;
      existing.eventDate = incoming.eventDate;
      existing.eventType = incoming.eventType;
      existing.updatedAt = incoming.updatedAt;
      return eventBox.put(existing);
    }
    return eventBox.put(incoming);
  }

  EventEntity? getEventByUid(String uid) =>
      eventBox.query(EventEntity_.uid.equals(uid)).build().findFirst();

  List<EventEntity> listEvents() => eventBox.getAll();

  List<EventEntity> eventsForPerson(String personUid) {
    final person = personBox.query(PersonEntity_.uid.equals(personUid)).build().findFirst();
    if (person == null) return [];
    return person.events.toList();
  }

  void deleteEvent(String uid) {
    final event = getEventByUid(uid);
    if (event != null) eventBox.remove(event.obxId);
  }
}
