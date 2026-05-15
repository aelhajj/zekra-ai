// ignore_for_file: library_private_types_in_public_api
part of '../zekra_store.dart';

mixin MemoriesMixin on _ZekraStoreBoxes {
  int putMemory(MemoryEntity memory) => memoryBox.put(memory);

  MemoryEntity? getMemoryByUid(String uid) =>
      memoryBox.query(MemoryEntity_.uid.equals(uid)).build().findFirst();

  List<MemoryEntity> listMemories() => memoryBox.getAll();

  List<MemoryEntity> memoriesForPerson(String personUid) {
    final person = personBox.query(PersonEntity_.uid.equals(personUid)).build().findFirst();
    if (person == null) return [];
    return person.memories.toList();
  }

  List<MemoryEntity> memoriesForPhoto(String photoUid) {
    final photo = photoBox.query(PhotoEntity_.uid.equals(photoUid)).build().findFirst();
    if (photo == null) return const [];
    return memoryBox
        .query(MemoryEntity_.photo.equals(photo.obxId))
        .build()
        .find();
  }

  List<MemoryEntity> searchMemoriesByTitle(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    return memoryBox
        .query(MemoryEntity_.title.contains(trimmed, caseSensitive: false))
        .build()
        .find();
  }

  /// Description fallback for `searchMemoriesByTitle` — title-first keeps
  /// precision high; description matches are noisier.
  List<MemoryEntity> searchMemoriesByDescription(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    return memoryBox
        .query(MemoryEntity_.description.contains(trimmed, caseSensitive: false))
        .build()
        .find();
  }

  void deleteMemory(String uid) {
    final memory = getMemoryByUid(uid);
    if (memory != null) memoryBox.remove(memory.obxId);
  }
}
