// ignore_for_file: library_private_types_in_public_api
part of '../zekra_store.dart';

mixin NotesEventsMixin on _ZekraStoreBoxes {
  int putNote(NoteEntity note) => noteBox.put(note);

  List<NoteEntity> notesByTopic(String topic) =>
      noteBox.query(NoteEntity_.topic.equals(topic)).build().find();

  /// Fuzzy: topic contains or is contained by [query]. Excludes exact
  /// matches (callers fall through from `notesByTopic`). Topics under 3 chars
  /// are skipped — short `t` makes `q.contains(t)` true for nearly every
  /// query and pulls stub notes into every lookup.
  List<NoteEntity> notesByTopicSubstring(String query) {
    final q = query.toLowerCase();
    if (q.length < 3) return const [];
    return noteBox
        .getAll()
        .where((note) {
          final t = note.topic.toLowerCase();
          if (t.length < 3 || t == q) return false;
          return t.contains(q) || q.contains(t);
        })
        .toList();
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
