// ignore_for_file: library_private_types_in_public_api
part of '../zekra_store.dart';

mixin PeopleMixin on _ZekraStoreBoxes {
  int putPerson(PersonEntity person) => personBox.put(person);

  PersonEntity? getPersonByUid(String uid) =>
      personBox.query(PersonEntity_.uid.equals(uid)).build().findFirst();

  PersonEntity getPersonOrThrow(String uid) {
    final person = getPersonByUid(uid);
    if (person == null) throw StateError('Person not found: $uid');
    return person;
  }

  List<PersonEntity> listPeople() => personBox.getAll();

  /// Default excludes the SELF row — patient shouldn't surface in agent
  /// fuzzy-match. Caregiver kinship flows pass [includeSelf]=true.
  ///
  /// Two-tier match: substring `contains` first (covers exact + prefix +
  /// "Sara"→"Sarah"), then Levenshtein ≤ 2 fallback (catches sound-alike STT
  /// mishears like "Born"→"Bjorn", "Dawn"→"Doan", "Khalid"→"Khaled",
  /// "Mark"→"Marc"). Without the fuzzy tier the model says "could you tell me
  /// more about that person" when the patient just mispronounced a seeded
  /// family member's name.
  List<PersonEntity> findPeopleByName(String name, {bool includeSelf = false}) {
    final condition = includeSelf
        ? PersonEntity_.name.contains(name, caseSensitive: false)
        : PersonEntity_.name.contains(name, caseSensitive: false) &
            PersonEntity_.isSelf.equals(false);
    final substring = personBox.query(condition).build().find();
    if (substring.isNotEmpty) return substring;

    final query = name.trim().toLowerCase();
    if (query.length < 3) return const [];
    final candidates = personBox.getAll().where((p) {
      if (!includeSelf && p.isSelf) return false;
      return p.name.trim().isNotEmpty;
    });
    final maxDistance = query.length <= 3 ? 1 : 2;
    final matches = <(int, PersonEntity)>[];
    for (final p in candidates) {
      // Match against the longest single token of the person's name — surname
      // mishears shouldn't drown out first-name ones, and "John Smith" should
      // be reachable from "Smyth" via the last token.
      final tokens = p.name.toLowerCase().split(RegExp(r'\s+'));
      var best = 1 << 30;
      for (final t in tokens) {
        if (t.length < 3) continue;
        final d = _levenshtein(query, t);
        if (d < best) best = d;
      }
      if (best <= maxDistance) matches.add((best, p));
    }
    matches.sort((a, b) => a.$1.compareTo(b.$1));
    return matches.map((m) => m.$2).toList();
  }

  // Two-row dynamic-programming Levenshtein. O(|a|*|b|) but our names are
  // 3-20 chars and the list is small, so this stays sub-millisecond.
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
          curr[j - 1] + 1,        // insertion
          prev[j] + 1,            // deletion
          prev[j - 1] + cost,     // substitution
        ].reduce((x, y) => x < y ? x : y);
      }
      final tmp = prev; prev = curr; curr = tmp;
    }
    return prev[b.length];
  }

  PersonEntity? selfPerson() =>
      personBox.query(PersonEntity_.isSelf.equals(true)).build().findFirst();

  /// Caregiver pick: store [faceUid] as this person's avatar. Pass null to
  /// clear the pick and fall back to the highest-`detectionScore` face.
  /// No-op if the person doesn't exist.
  void setPrimaryFace(String personUid, String? faceUid) {
    final person = getPersonByUid(personUid);
    if (person == null) return;
    person.primaryFaceUid = faceUid;
    personBox.put(person);
  }

  /// Cascade: relationship edges + face detections, then the person. The face
  /// cascade matters because HNSW still serves orphaned vectors and would
  /// match new queries to a ghost identity.
  void deletePerson(String uid) {
    store.runInTransaction(TxMode.write, () {
      final person = getPersonByUid(uid);
      if (person == null) return;
      if (person.isSelf) {
        throw StateError('Cannot delete the SELF person');
      }
      final obxId = person.obxId;
      final incidentEdges = relationshipBox
          .query(RelationshipEntity_.fromPerson.equals(obxId) |
              RelationshipEntity_.toPerson.equals(obxId))
          .build()
          .find();
      for (final edge in incidentEdges) {
        relationshipBox.remove(edge.obxId);
      }
      final orphanFaces = faceBox
          .query(FaceDetectionEntity_.person.equals(obxId))
          .build()
          .find();
      for (final face in orphanFaces) {
        faceBox.remove(face.obxId);
      }
      personBox.remove(obxId);
    });
  }

  // Atomic-edge model. See docs/decisions.md 2026-04-27.
  //   parent / non-kin: one row, inverse derived at query time.
  //   spouse / sibling: symmetric, both directions written.

  /// Removes every edge between {uidA, uidB} (either direction). Re-selecting
  /// a role on the People sheet should replace, not stack.
  int clearRelationshipsBetween(String uidA, String uidB) {
    return store.runInTransaction(TxMode.write, () {
      final personA = getPersonByUid(uidA);
      final personB = getPersonByUid(uidB);
      if (personA == null || personB == null) return 0;
      final aId = personA.obxId;
      final bId = personB.obxId;
      final hits = relationshipBox
          .query((RelationshipEntity_.fromPerson.equals(aId) &
                  RelationshipEntity_.toPerson.equals(bId)) |
              (RelationshipEntity_.fromPerson.equals(bId) &
                  RelationshipEntity_.toPerson.equals(aId)))
          .build()
          .find();
      for (final edge in hits) {
        relationshipBox.remove(edge.obxId);
      }
      return hits.length;
    });
  }

  /// Enforces singleton roles (`caregiver`, `spouse`) — picking a new one
  /// shouldn't silently leave the prior one wired up.
  int removeAllRelationshipsOfTypeFor(String uid, String type) {
    return store.runInTransaction(TxMode.write, () {
      final person = getPersonByUid(uid);
      if (person == null) return 0;
      final pid = person.obxId;
      final hits = relationshipBox
          .query((RelationshipEntity_.fromPerson.equals(pid) |
                  RelationshipEntity_.toPerson.equals(pid)) &
              RelationshipEntity_.relationType.equals(type))
          .build()
          .find();
      for (final edge in hits) {
        relationshipBox.remove(edge.obxId);
      }
      return hits.length;
    });
  }

  /// Multi-select role chips: unticking "Spouse" removes spouse edges only,
  /// leaving a coexisting "Caregiver" edge intact.
  int removeRelationshipOfType(String uidA, String uidB, String type) {
    return store.runInTransaction(TxMode.write, () {
      final personA = getPersonByUid(uidA);
      final personB = getPersonByUid(uidB);
      if (personA == null || personB == null) return 0;
      final aId = personA.obxId;
      final bId = personB.obxId;
      final hits = relationshipBox
          .query(((RelationshipEntity_.fromPerson.equals(aId) &
                      RelationshipEntity_.toPerson.equals(bId)) |
                  (RelationshipEntity_.fromPerson.equals(bId) &
                      RelationshipEntity_.toPerson.equals(aId))) &
              RelationshipEntity_.relationType.equals(type))
          .build()
          .find();
      for (final edge in hits) {
        relationshipBox.remove(edge.obxId);
      }
      return hits.length;
    });
  }

  int writeRelationship(String fromUid, String toUid, String type) {
    if (!RelationType.all.contains(type)) {
      throw ArgumentError.value(type, 'type', 'unknown RelationType');
    }
    if (fromUid == toUid) {
      throw ArgumentError('relationship endpoints must differ');
    }
    return store.runInTransaction(TxMode.write, () {
      final fromPerson = getPersonOrThrow(fromUid);
      final toPerson = getPersonOrThrow(toUid);

      final existing = relationshipBox
          .query(RelationshipEntity_.fromPerson.equals(fromPerson.obxId) &
              RelationshipEntity_.toPerson.equals(toPerson.obxId) &
              RelationshipEntity_.relationType.equals(type))
          .build()
          .findFirst();
      if (existing != null) return existing.obxId;

      final primary = RelationshipEntity(relationType: type)
        ..fromPerson.target = fromPerson
        ..toPerson.target = toPerson;
      final primaryId = relationshipBox.put(primary);

      if (RelationType.symmetric.contains(type)) {
        final inverse = relationshipBox
            .query(RelationshipEntity_.fromPerson.equals(toPerson.obxId) &
                RelationshipEntity_.toPerson.equals(fromPerson.obxId) &
                RelationshipEntity_.relationType.equals(type))
            .build()
            .findFirst();
        if (inverse == null) {
          relationshipBox.put(
            RelationshipEntity(relationType: type)
              ..fromPerson.target = toPerson
              ..toPerson.target = fromPerson,
          );
        }
      }

      // Sibling is an equivalence relation — eagerly close the group so
      // describeRelationToSelf doesn't fall through to 'family' and the
      // parent set unions across siblings (MVP no half/step).
      if (type == RelationType.sibling) {
        _closeSiblingGroup(fromPerson, toPerson);
      }

      // Parent-after-siblings ordering: propagate the new parent to the
      // child's existing siblings to keep the shared-parents invariant.
      if (type == RelationType.parent) {
        _propagateParentToSiblings(fromPerson, toPerson);
      }

      // MVP invariant: at most one spouse. Debug-only — release tolerates
      // rather than crash the caregiver mid-edit.
      assert(() {
        if (type != RelationType.spouse) return true;
        for (final personObxId in [fromPerson.obxId, toPerson.obxId]) {
          final spouseRows = relationshipBox
              .query(RelationshipEntity_.fromPerson.equals(personObxId) &
                  RelationshipEntity_.relationType.equals(RelationType.spouse))
              .build()
              .find();
          if (spouseRows.length > 1) {
            throw StateError(
              'Person $personObxId now has ${spouseRows.length} spouse rows — '
              'multi-spouse is out of scope for MVP',
            );
          }
        }
        return true;
      }());

      return primaryId;
    });
  }

  /// Idempotent migration for legacy sibling rows written before eager
  /// closure was added. Safe to call every app start.
  void backfillSiblingClosure() {
    store.runInTransaction(TxMode.write, () {
      final rows = relationshipBox
          .query(RelationshipEntity_.relationType.equals(RelationType.sibling))
          .build()
          .find();
      for (final edge in rows) {
        final from = edge.fromPerson.target;
        final to = edge.toPerson.target;
        if (from == null || to == null) continue;
        _closeSiblingGroup(from, to);
      }
    });
  }

  /// Caller must be inside a write transaction.
  void _closeSiblingGroup(PersonEntity a, PersonEntity b) {
    final group = <int, PersonEntity>{a.obxId: a, b.obxId: b};
    for (final seed in [a, b]) {
      final peers = relationshipBox
          .query(RelationshipEntity_.fromPerson.equals(seed.obxId) &
              RelationshipEntity_.relationType.equals(RelationType.sibling))
          .build()
          .find();
      for (final edge in peers) {
        final peer = edge.toPerson.target;
        if (peer != null) group[peer.obxId] = peer;
      }
    }
    final members = group.values.toList();
    for (final x in members) {
      for (final y in members) {
        if (x.obxId == y.obxId) continue;
        final exists = relationshipBox
            .query(RelationshipEntity_.fromPerson.equals(x.obxId) &
                RelationshipEntity_.toPerson.equals(y.obxId) &
                RelationshipEntity_.relationType.equals(RelationType.sibling))
            .build()
            .findFirst();
        if (exists != null) continue;
        relationshipBox.put(
          RelationshipEntity(relationType: RelationType.sibling)
            ..fromPerson.target = x
            ..toPerson.target = y,
        );
      }
    }

    // Union parent sets across the group — MVP treats every sibling as a
    // full sibling (no half/step). Without this, adding a sibling through a
    // child's card leaves the new sibling unparented and
    // describeRelationToSelf falls through to 'family' instead of 'child'.
    final allParents = <int, PersonEntity>{};
    for (final m in members) {
      final parentRows = relationshipBox
          .query(RelationshipEntity_.toPerson.equals(m.obxId) &
              RelationshipEntity_.relationType.equals(RelationType.parent))
          .build()
          .find();
      for (final edge in parentRows) {
        final parent = edge.fromPerson.target;
        if (parent != null) allParents[parent.obxId] = parent;
      }
    }
    for (final parent in allParents.values) {
      for (final m in members) {
        if (parent.obxId == m.obxId) continue;
        final exists = relationshipBox
            .query(RelationshipEntity_.fromPerson.equals(parent.obxId) &
                RelationshipEntity_.toPerson.equals(m.obxId) &
                RelationshipEntity_.relationType.equals(RelationType.parent))
            .build()
            .findFirst();
        if (exists != null) continue;
        relationshipBox.put(
          RelationshipEntity(relationType: RelationType.parent)
            ..fromPerson.target = parent
            ..toPerson.target = m,
        );
      }
    }
  }

  /// Keeps shared-parents invariant when parent edges arrive after sibling
  /// edges. Caller owns the write transaction.
  void _propagateParentToSiblings(
      PersonEntity parent, PersonEntity child) {
    final siblingRows = relationshipBox
        .query(RelationshipEntity_.fromPerson.equals(child.obxId) &
            RelationshipEntity_.relationType.equals(RelationType.sibling))
        .build()
        .find();
    for (final edge in siblingRows) {
      final sibling = edge.toPerson.target;
      if (sibling == null || sibling.obxId == parent.obxId) continue;
      final exists = relationshipBox
          .query(RelationshipEntity_.fromPerson.equals(parent.obxId) &
              RelationshipEntity_.toPerson.equals(sibling.obxId) &
              RelationshipEntity_.relationType.equals(RelationType.parent))
          .build()
          .findFirst();
      if (exists != null) continue;
      relationshipBox.put(
        RelationshipEntity(relationType: RelationType.parent)
          ..fromPerson.target = parent
          ..toPerson.target = sibling,
      );
    }
  }

  /// Symmetric types also remove the inverse row in the same transaction.
  void deleteRelationship(int relationshipObxId) {
    store.runInTransaction(TxMode.write, () {
      final edge = relationshipBox.get(relationshipObxId);
      if (edge == null) return;
      relationshipBox.remove(relationshipObxId);
      if (!RelationType.symmetric.contains(edge.relationType)) return;
      final fromObxId = edge.fromPerson.targetId;
      final toObxId = edge.toPerson.targetId;
      final inverse = relationshipBox
          .query(RelationshipEntity_.fromPerson.equals(toObxId) &
              RelationshipEntity_.toPerson.equals(fromObxId) &
              RelationshipEntity_.relationType.equals(edge.relationType))
          .build()
          .findFirst();
      if (inverse != null) relationshipBox.remove(inverse.obxId);
    });
  }

  List<RelationshipEntity> relationshipsForPerson(String personUid) {
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    final obxId = person.obxId;
    return relationshipBox
        .query(RelationshipEntity_.fromPerson.equals(obxId) |
               RelationshipEntity_.toPerson.equals(obxId))
        .build()
        .find();
  }

  List<RelationshipEntity> listRelationships() => relationshipBox.getAll();

  /// Frozen snapshot for pure-Dart traversal — one read of Person +
  /// Relationship boxes, no further ObjectBox calls needed.
  RelationGraphSnapshot relationGraphSnapshot() {
    return RelationGraphSnapshot.from(
      people: listPeople(),
      relationships: listRelationships(),
    );
  }

  List<PersonEntity> parentsOf(String personUid) {
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    final edges = relationshipBox
        .query(RelationshipEntity_.toPerson.equals(person.obxId) &
            RelationshipEntity_.relationType.equals(RelationType.parent))
        .build()
        .find();
    return edges.map((e) => e.fromPerson.target).whereType<PersonEntity>().toList();
  }

  /// Child direction is derived from `parent(person, X)`, never stored.
  List<PersonEntity> childrenOf(String personUid) {
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    final edges = relationshipBox
        .query(RelationshipEntity_.fromPerson.equals(person.obxId) &
            RelationshipEntity_.relationType.equals(RelationType.parent))
        .build()
        .find();
    return edges.map((e) => e.toPerson.target).whereType<PersonEntity>().toList();
  }

  List<PersonEntity> spousesOf(String personUid) =>
      _symmetricPeers(personUid, RelationType.spouse);

  List<PersonEntity> siblingsOf(String personUid) =>
      _symmetricPeers(personUid, RelationType.sibling);

  /// [role] must be canonical — callers needing alias-resolution pass
  /// through `RelationRole.fromAlias` first.
  List<PersonEntity> findPeopleByRelationToSelf(String role) {
    final self = selfPerson();
    if (self == null) return const [];
    return switch (role) {
      RelationRole.parent => parentsOf(self.uid),
      RelationRole.child => childrenOf(self.uid),
      RelationRole.spouse => spousesOf(self.uid),
      RelationRole.sibling => siblingsOf(self.uid),
      _ => _nonKinPeersOf(self, role),
    };
  }

  List<PersonEntity> _nonKinPeersOf(PersonEntity self, String role) {
    final edges = relationshipBox
        .query(RelationshipEntity_.fromPerson.equals(self.obxId) &
            RelationshipEntity_.relationType.equals(role))
        .build()
        .find();
    return edges.map((e) => e.toPerson.target).whereType<PersonEntity>().toList();
  }

  /// v1 stores non-kin as outgoing edges from SELF; for SELF returns the
  /// doctor/friend/neighbor/caregiver rows, otherwise either direction.
  List<PersonEntity> nonKinOf(String personUid) {
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    final edges = relationshipBox
        .query((RelationshipEntity_.fromPerson.equals(person.obxId) |
                RelationshipEntity_.toPerson.equals(person.obxId)) &
            RelationshipEntity_.relationType.oneOf(RelationType.nonKin.toList()))
        .build()
        .find();
    return edges
        .map((e) => e.fromPerson.targetId == person.obxId
            ? e.toPerson.target
            : e.fromPerson.target)
        .whereType<PersonEntity>()
        .toList();
  }

  /// One-shot dedupe: merge PersonEntity rows that share the same
  /// case-insensitive name. Three independent creator call sites (Add Relative
  /// dialog, memory_form_page._buildNewPerson, ingest_pipeline) all blindly
  /// insert a fresh UUID-keyed Person without a name-lookup guard, so the same
  /// human can end up with N rows. Idempotent — groups of size 1 are no-ops.
  ///
  /// Merge rule: keep the row with the most face_detections (tiebreak: lowest
  /// obxId, i.e. the oldest). Move all incident references (face detections,
  /// events, reminders, relationship edges, memory backlinks) to the kept
  /// row, fill empty prose fields from duplicates, then delete the duplicates.
  /// Self-edges produced by the merge are dropped; duplicate relationship
  /// edges by (from, to, type) are deduped.
  ///
  /// Returns the number of duplicate rows removed.
  int dedupePeopleByName() {
    return store.runInTransaction(TxMode.write, () {
      final all = personBox.getAll().where((p) => !p.isSelf).toList();
      final groups = <String, List<PersonEntity>>{};
      for (final p in all) {
        final key = p.name.trim().toLowerCase();
        if (key.isEmpty) continue;
        groups.putIfAbsent(key, () => []).add(p);
      }
      var removed = 0;
      for (final group in groups.values) {
        if (group.length < 2) continue;
        group.sort((a, b) {
          final byFaces = b.faceDetections.length.compareTo(a.faceDetections.length);
          if (byFaces != 0) return byFaces;
          return a.obxId.compareTo(b.obxId);
        });
        final primary = group.first;
        for (final dup in group.skip(1)) {
          _mergePersonInto(primary, dup);
          personBox.remove(dup.obxId);
          removed++;
        }
      }
      if (removed > 0) {
        debugPrint('dedupePeopleByName: merged $removed duplicate person row(s)');
      }
      return removed;
    });
  }

  /// Repoint every incident reference from [dup] to [primary]. Caller owns
  /// the write transaction. Does NOT delete [dup] — caller does that.
  void _mergePersonInto(PersonEntity primary, PersonEntity dup) {
    // Prose fields: fill primary's empties from dup.
    primary.relationship = primary.relationship.isNotEmpty
        ? primary.relationship
        : dup.relationship;
    primary.dateOfBirth ??= dup.dateOfBirth;
    primary.description ??= dup.description;
    primary.notes ??= dup.notes;
    primary.gender ??= dup.gender;
    primary.primaryFaceUid ??= dup.primaryFaceUid;

    // Face detections (ToMany backlink owned by FaceDetectionEntity.person).
    final faces = faceBox
        .query(FaceDetectionEntity_.person.equals(dup.obxId))
        .build()
        .find();
    for (final face in faces) {
      face.person.targetId = primary.obxId;
      faceBox.put(face);
    }

    // Events.
    final events = eventBox
        .query(EventEntity_.person.equals(dup.obxId))
        .build()
        .find();
    for (final ev in events) {
      ev.person.targetId = primary.obxId;
      eventBox.put(ev);
    }

    // Reminders.
    final reminders = reminderBox
        .query(ReminderEntity_.person.equals(dup.obxId))
        .build()
        .find();
    for (final r in reminders) {
      r.person.targetId = primary.obxId;
      reminderBox.put(r);
    }

    // Relationship edges (both directions). Drop self-edges produced by the
    // merge; dedupe (from, to, type) triples that collapsed onto an existing
    // edge.
    final relEdges = relationshipBox
        .query(RelationshipEntity_.fromPerson.equals(dup.obxId) |
            RelationshipEntity_.toPerson.equals(dup.obxId))
        .build()
        .find();
    for (final edge in relEdges) {
      if (edge.fromPerson.targetId == dup.obxId) {
        edge.fromPerson.targetId = primary.obxId;
      }
      if (edge.toPerson.targetId == dup.obxId) {
        edge.toPerson.targetId = primary.obxId;
      }
      if (edge.fromPerson.targetId == edge.toPerson.targetId) {
        relationshipBox.remove(edge.obxId);
        continue;
      }
      final twin = relationshipBox
          .query(RelationshipEntity_.fromPerson.equals(edge.fromPerson.targetId) &
              RelationshipEntity_.toPerson.equals(edge.toPerson.targetId) &
              RelationshipEntity_.relationType.equals(edge.relationType))
          .build()
          .find()
          .where((other) => other.obxId != edge.obxId)
          .toList();
      if (twin.isNotEmpty) {
        relationshipBox.remove(edge.obxId);
      } else {
        relationshipBox.put(edge);
      }
    }

    // Memory backlinks: MemoryEntity.people is the @Backlink, PersonEntity.memories
    // is the owning ToMany. Move each memory link from dup to primary.
    final dupMemories = List<MemoryEntity>.from(dup.memories);
    for (final mem in dupMemories) {
      if (!primary.memories.any((m) => m.obxId == mem.obxId)) {
        primary.memories.add(mem);
      }
    }
    dup.memories.clear();
    personBox.put(dup); // persist memory removals before the dup is deleted
    personBox.put(primary);
  }

  List<PersonEntity> _symmetricPeers(String personUid, String type) {
    assert(RelationType.symmetric.contains(type));
    final person = getPersonByUid(personUid);
    if (person == null) return [];
    // Symmetric edges are written both ways; reading via fromPerson alone
    // avoids returning the same peer twice.
    final edges = relationshipBox
        .query(RelationshipEntity_.fromPerson.equals(person.obxId) &
            RelationshipEntity_.relationType.equals(type))
        .build()
        .find();
    return edges.map((e) => e.toPerson.target).whereType<PersonEntity>().toList();
  }
}
