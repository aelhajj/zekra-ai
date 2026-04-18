import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_store.dart';
import '../../main.dart';
import '../../models/entities.dart';
import '../shared/theme.dart';

class ManageTab extends StatefulWidget {
  const ManageTab({super.key});

  @override
  State<ManageTab> createState() => _ManageTabState();
}

class _ManageTabState extends State<ManageTab> {
  late final ZekraStore _store;
  List<PersonEntity> _people = [];

  @override
  void initState() {
    super.initState();
    _store = ZekraStore(objectboxStore);
    _refresh();
  }

  void _refresh() {
    setState(() {
      _people = _store.listPeople();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Scaffold(
        body: _people.isEmpty
            ? _EmptyState()
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                itemCount: _people.length + 1, // +1 for header
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text('People', style: theme.textTheme.headlineLarge),
                    );
                  }
                  final person = _people[index - 1];
                  return _PersonCard(
                    person: person,
                    store: _store,
                    onChanged: _refresh,
                  );
                },
              ),
        floatingActionButton: Semantics(
          label: 'Add a new person',
          child: FloatingActionButton.extended(
            onPressed: () => _openPersonForm(context),
            icon: const Icon(Icons.person_add),
            label: const Text('Add Person'),
          ),
        ),
      ),
    );
  }

  Future<void> _openPersonForm(BuildContext context, {PersonEntity? existing}) async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _PersonFormPage(store: _store, existing: existing),
      ),
    );
    if (result == true) _refresh();
  }
}

class _EmptyState extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Center(
      child: Padding(
        padding: edgeInsets,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.people_outline, size: 80, color: colors.outlineVariant),
            gapMedium,
            Text(
              'No people added yet',
              style: theme.textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
            gapSmall,
            Text(
              'Tap the button below to add\nfamily members and friends',
              style: theme.textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _PersonCard extends StatelessWidget {
  final PersonEntity person;
  final ZekraStore store;
  final VoidCallback onChanged;
  const _PersonCard({required this.person, required this.store, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final memoryCount = store.memoriesForPerson(person.uid).length;

    return Card(
      child: Semantics(
        label: '${person.name}, ${person.relationship}',
        child: ListTile(
          leading: CircleAvatar(
            radius: 28,
            backgroundColor: colors.primaryContainer,
            child: Text(
              person.name.isNotEmpty ? person.name[0].toUpperCase() : '?',
              style: theme.textTheme.headlineMedium?.copyWith(color: colors.onPrimaryContainer),
            ),
          ),
          title: Text(person.name, style: theme.textTheme.titleMedium),
          subtitle: Text(
            '${person.relationship}${memoryCount > 0 ? " · $memoryCount memories" : ""}',
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
          ),
          trailing: IconButton(
            onPressed: () => _showActions(context),
            icon: const Icon(Icons.more_vert, size: 24),
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => _PersonDetailPage(person: person, store: store, onChanged: onChanged),
            ),
          ),
        ),
      ),
    );
  }

  void _showActions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit, size: 28),
              title: const Text('Edit'),
              onTap: () async {
                Navigator.pop(ctx);
                final result = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => _PersonFormPage(store: store, existing: person),
                  ),
                );
                if (result == true) onChanged();
              },
            ),
            ListTile(
              leading: Icon(Icons.delete, size: 28, color: Theme.of(context).colorScheme.error),
              title: Text('Delete', style: TextStyle(color: Theme.of(context).colorScheme.error)),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDelete(context);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete person?'),
        content: Text('Are you sure you want to remove ${person.name}? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              store.deletePerson(person.uid);
              Navigator.pop(ctx);
              onChanged();
            },
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}

// ─── Person detail page ───────────────────────────────────────────────────

class _PersonDetailPage extends StatelessWidget {
  final PersonEntity person;
  final ZekraStore store;
  final VoidCallback onChanged;

  const _PersonDetailPage({
    required this.person,
    required this.store,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final memories = store.memoriesForPerson(person.uid);
    final events = store.eventsForPerson(person.uid);

    return Scaffold(
      appBar: AppBar(
        title: Text(person.name),
        actions: [
          IconButton(
            onPressed: () async {
              final result = await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => _PersonFormPage(store: store, existing: person),
                ),
              );
              if (result == true) {
                onChanged();
                if (context.mounted) Navigator.pop(context);
              }
            },
            icon: const Icon(Icons.edit),
          ),
        ],
      ),
      body: ListView(
        padding: edgeInsets,
        children: [
          // Profile header
          Center(
            child: CircleAvatar(
              radius: 48,
              backgroundColor: colors.primaryContainer,
              child: Text(
                person.name.isNotEmpty ? person.name[0].toUpperCase() : '?',
                style: theme.textTheme.displayLarge?.copyWith(color: colors.onPrimaryContainer),
              ),
            ),
          ),
          gapMedium,
          Text(person.name, style: theme.textTheme.headlineLarge, textAlign: TextAlign.center),
          Text(
            person.relationship,
            style: theme.textTheme.bodyLarge?.copyWith(color: colors.primary),
            textAlign: TextAlign.center,
          ),

          if (person.description != null && person.description!.isNotEmpty) ...[
            gapMedium,
            Text(person.description!, style: theme.textTheme.bodyLarge),
          ],

          if (person.dateOfBirth != null) ...[
            gapSmall,
            Text(
              'Born: ${person.dateOfBirth}',
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],

          // Memories
          if (memories.isNotEmpty) ...[
            gapLarge,
            Text('Memories', style: theme.textTheme.titleLarge),
            gapSmall,
            for (final memory in memories)
              Card(
                child: ListTile(
                  title: Text(memory.title),
                  subtitle: Text(memory.description, maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: memory.date != null ? Text(memory.date!) : null,
                ),
              ),
          ],

          // Events
          if (events.isNotEmpty) ...[
            gapLarge,
            Text('Events', style: theme.textTheme.titleLarge),
            gapSmall,
            for (final event in events)
              Card(
                child: ListTile(
                  title: Text(event.title),
                  subtitle: Text(event.eventDate),
                ),
              ),
          ],

          // Add memory button
          gapLarge,
          OutlinedButton.icon(
            onPressed: () async {
              final result = await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => _MemoryFormPage(store: store, person: person),
                ),
              );
              if (result == true) onChanged();
            },
            icon: const Icon(Icons.add),
            label: const Text('Add Memory'),
          ),
          gapLarge,
        ],
      ),
    );
  }
}

// ─── Person form (add / edit) ─────────────────────────────────────────────

class _PersonFormPage extends StatefulWidget {
  final ZekraStore store;
  final PersonEntity? existing;

  const _PersonFormPage({required this.store, this.existing});

  @override
  State<_PersonFormPage> createState() => _PersonFormPageState();
}

class _PersonFormPageState extends State<_PersonFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _relationshipController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _dobController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.existing?.name ?? '');
    _relationshipController = TextEditingController(text: widget.existing?.relationship ?? '');
    _descriptionController = TextEditingController(text: widget.existing?.description ?? '');
    _dobController = TextEditingController(text: widget.existing?.dateOfBirth ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _relationshipController.dispose();
    _descriptionController.dispose();
    _dobController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    if (widget.existing != null) {
      // Update existing
      widget.existing!.name = _nameController.text.trim();
      widget.existing!.relationship = _relationshipController.text.trim();
      widget.existing!.description = _descriptionController.text.trim();
      widget.existing!.dateOfBirth = _dobController.text.trim().isNotEmpty
          ? _dobController.text.trim() : null;
      widget.store.putPerson(widget.existing!);
    } else {
      // Create new
      const uuid = Uuid();
      final person = PersonEntity(
        uid: 'p_${uuid.v4().substring(0, 12)}',
        name: _nameController.text.trim(),
        relationship: _relationshipController.text.trim(),
        description: _descriptionController.text.trim().isNotEmpty
            ? _descriptionController.text.trim() : null,
        dateOfBirth: _dobController.text.trim().isNotEmpty
            ? _dobController.text.trim() : null,
      );
      widget.store.putPerson(person);
    }

    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(isEditing ? 'Edit Person' : 'Add Person'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: edgeInsets,
          children: [
            gapMedium,
            Semantics(
              label: 'Person name',
              child: TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g. Sarah',
                ),
                textCapitalization: TextCapitalization.words,
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Name is required' : null,
              ),
            ),
            gapMedium,
            Semantics(
              label: 'Relationship to patient',
              child: TextFormField(
                controller: _relationshipController,
                decoration: const InputDecoration(
                  labelText: 'Relationship',
                  hintText: 'e.g. Daughter, Friend, Doctor',
                ),
                textCapitalization: TextCapitalization.words,
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Relationship is required' : null,
              ),
            ),
            gapMedium,
            TextFormField(
              controller: _descriptionController,
              decoration: const InputDecoration(
                labelText: 'Description (optional)',
                hintText: 'e.g. Lives in Beirut, loves gardening',
              ),
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
            ),
            gapMedium,
            TextFormField(
              controller: _dobController,
              decoration: const InputDecoration(
                labelText: 'Date of birth (optional)',
                hintText: 'e.g. 1985-03-15',
              ),
              keyboardType: TextInputType.datetime,
            ),
            gapLarge,
            FilledButton(
              onPressed: _save,
              child: Text(isEditing ? 'Save Changes' : 'Add Person'),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Memory form (add) ───────────────────────────────────────────────────

class _MemoryFormPage extends StatefulWidget {
  final ZekraStore store;
  final PersonEntity person;

  const _MemoryFormPage({required this.store, required this.person});

  @override
  State<_MemoryFormPage> createState() => _MemoryFormPageState();
}

class _MemoryFormPageState extends State<_MemoryFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _dateController = TextEditingController();

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _dateController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    const uuid = Uuid();
    final memory = MemoryEntity(
      uid: 'mem_${uuid.v4().substring(0, 12)}',
      title: _titleController.text.trim(),
      description: _descriptionController.text.trim(),
      date: _dateController.text.trim().isNotEmpty ? _dateController.text.trim() : null,
    );
    widget.store.putMemory(memory);

    // Link to person
    widget.person.memories.add(memory);
    widget.store.putPerson(widget.person);

    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Add Memory for ${widget.person.name}')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: edgeInsets,
          children: [
            gapMedium,
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Title',
                hintText: 'e.g. Wedding Day, Trip to Paris',
              ),
              textCapitalization: TextCapitalization.sentences,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Title is required' : null,
            ),
            gapMedium,
            TextFormField(
              controller: _descriptionController,
              decoration: const InputDecoration(
                labelText: 'Description',
                hintText: 'What happened? Who was there?',
              ),
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Description is required' : null,
            ),
            gapMedium,
            TextFormField(
              controller: _dateController,
              decoration: const InputDecoration(
                labelText: 'Date (optional)',
                hintText: 'e.g. 1985, Summer 2003',
              ),
            ),
            gapLarge,
            FilledButton(
              onPressed: _save,
              child: const Text('Save Memory'),
            ),
          ],
        ),
      ),
    );
  }
}
