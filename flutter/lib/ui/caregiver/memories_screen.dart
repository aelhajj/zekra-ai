import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import 'memories_screen/memory_form_page.dart';
import 'memories_screen/memory_tile.dart';

export 'memories_screen/memory_form_page.dart' show MemoryFormPage;

/// Caregiver-only screen. Cross-person memory list — distinct from the
/// per-person "Add Memory" form embedded in `manage_tab.dart` which forces a
/// single-person link. This screen lets the caregiver author a memory and
/// tag *several* people (a wedding involves many).
class MemoriesScreen extends ConsumerStatefulWidget {
  const MemoriesScreen({super.key});

  @override
  ConsumerState<MemoriesScreen> createState() => _MemoriesScreenState();
}

class _MemoriesScreenState extends ConsumerState<MemoriesScreen> {
  late final ZekraStore _store;

  @override
  void initState() {
    super.initState();
    _store = ref.read(zekraStoreProvider);
  }

  Future<void> _addMemory() async {
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const MemoryFormPage()));
  }

  Future<void> _editMemory(MemoryEntity memory) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => MemoryFormPage(existing: memory)),
    );
  }

  Future<void> _deleteMemory(MemoryEntity memory) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete memory?'),
        content: Text('"${memory.title}" will be removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    // Remove from each linked person before deleting the row, otherwise the
    // backlink leaves dangling references in person.memories.
    for (final person in memory.people) {
      person.memories.removeWhere((m) => m.uid == memory.uid);
      _store.putPerson(person);
    }
    _store.deleteMemory(memory.uid);
  }

  @override
  Widget build(BuildContext context) {
    final memories = [...?ref.watch(allMemoriesProvider).value]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    return Scaffold(
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: FilledButton.icon(
                onPressed: _addMemory,
                icon: const Icon(Icons.favorite_outline),
                label: const Text('Add memory'),
              ),
            ),
            if (memories.isEmpty)
              const Expanded(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'No memories yet.\n'
                      'Capture nostalgic moments — a wedding, a holiday, a '
                      'shared meal — and tag everyone who was there. The '
                      'patient sees these when they identify a face.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: memories.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) => MemoryTile(
                    memory: memories[i],
                    onEdit: () => _editMemory(memories[i]),
                    onDelete: () => _deleteMemory(memories[i]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
