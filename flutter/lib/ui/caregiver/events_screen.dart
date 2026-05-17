import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/google_calendar_service.dart';

/// Lists [EventEntity] rows split into Upcoming / Past.
class EventsScreen extends ConsumerStatefulWidget {
  const EventsScreen({super.key});

  @override
  ConsumerState<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends ConsumerState<EventsScreen> {
  late final ZekraStore _store;
  GoogleCalendarService? _calendarService;
  bool _isSyncing = false;

  @override
  void initState() {
    super.initState();
    _store = ref.read(zekraStoreProvider);
  }

  GoogleCalendarService get _calendar =>
      _calendarService ??= GoogleCalendarService();

  @override
  void dispose() {
    // TODO(dispose): GoogleCalendarService needs a dispose method to close its
    // underlying http.Client; for now we just drop the reference so the GC
    // can reclaim it once outstanding requests finish.
    _calendarService = null;
    super.dispose();
  }

  Future<void> _addEvent() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const _EventFormPage()),
    );
  }

  Future<void> _editEvent(EventEntity event) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => _EventFormPage(existing: event)),
    );
  }

  Future<void> _syncFromGoogle() async {
    if (_isSyncing) return;
    setState(() => _isSyncing = true);
    try {
      final events = await _calendar.fetchUpcoming();
      if (events.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No upcoming events found.')),
          );
        }
        return;
      }
      for (final event in events) {
        _store.upsertEvent(event);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Synced ${events.length} events from Google Calendar.')),
        );
      }
    } catch (e) {
      // Raw `$e` can include OAuth tokens or API URLs. Log it for debugging
      // but show the caregiver a generic message.
      debugPrint('Google Calendar sync failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Couldn't sync with Google Calendar. Try again later."),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  Future<void> _deleteEvent(EventEntity event) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete event?'),
        content: Text('"${event.title}" will be removed.'),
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
    _store.deleteEvent(event.uid);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = [...?ref.watch(allEventsProvider).value];
    final now = DateTime.now();
    final upcoming = <EventEntity>[];
    final past = <EventEntity>[];
    for (final e in all) {
      final dt = DateTime.tryParse(e.eventDate);
      if (dt != null && dt.isBefore(now)) {
        past.add(e);
      } else {
        upcoming.add(e);
      }
    }
    upcoming.sort((a, b) => a.eventDate.compareTo(b.eventDate));
    past.sort((a, b) => b.eventDate.compareTo(a.eventDate));

    return Scaffold(
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _addEvent,
                      icon: const Icon(Icons.event_outlined),
                      label: const Text('Add event'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _isSyncing ? null : _syncFromGoogle,
                      icon: _isSyncing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.calendar_month_outlined),
                      label: Text(_isSyncing ? 'Syncing…' : 'Sync Google'),
                    ),
                  ),
                ],
              ),
            ),
            if (all.isEmpty)
              const Expanded(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      "No events on the calendar.\n"
                      "Add upcoming visits, appointments, and social plans here. "
                      "The patient sees today's events in their daily summary.",
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    if (upcoming.isNotEmpty) ...[
                      _SectionHeader('Upcoming', upcoming.length, theme),
                      for (final e in upcoming)
                        _EventTile(
                          event: e,
                          onEdit: () => _editEvent(e),
                          onDelete: () => _deleteEvent(e),
                        ),
                    ],
                    if (past.isNotEmpty) ...[
                      _SectionHeader('Past', past.length, theme),
                      for (final e in past)
                        _EventTile(
                          event: e,
                          onEdit: () => _editEvent(e),
                          onDelete: () => _deleteEvent(e),
                        ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;
  final int count;
  final ThemeData theme;
  const _SectionHeader(this.label, this.count, this.theme);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Text(
          '$label ($count)',
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
}

class _EventTile extends StatelessWidget {
  final EventEntity event;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _EventTile({
    required this.event,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dt = DateTime.tryParse(event.eventDate)?.toLocal();
    final whenLabel = dt == null
        ? event.eventDate
        : '${_dateLabel(dt)} · ${_timeLabel(dt)}';
    final personName = event.person.target?.name;

    return ListTile(
      leading: Icon(_iconForType(event.eventType), size: 28),
      title: Text(event.title, style: theme.textTheme.titleMedium),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(whenLabel, style: theme.textTheme.bodySmall),
          if (personName != null && personName.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('with $personName',
                  style: theme.textTheme.bodySmall),
            ),
          if ((event.description ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(event.description!, style: theme.textTheme.bodyMedium),
            ),
        ],
      ),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline),
        onPressed: onDelete,
      ),
      onTap: onEdit,
      isThreeLine: true,
    );
  }
}

IconData _iconForType(String type) => switch (type) {
      'appointment' => Icons.medical_services_outlined,
      'social' => Icons.celebration_outlined,
      'visit' => Icons.home_outlined,
      _ => Icons.event_outlined,
    };

String _dateLabel(DateTime dt) =>
    '${dt.year}-${_pad(dt.month)}-${_pad(dt.day)}';

String _timeLabel(DateTime dt) => '${_pad(dt.hour)}:${_pad(dt.minute)}';

String _pad(int v) => v.toString().padLeft(2, '0');

const _eventTypes = ['visit', 'appointment', 'social', 'other'];

class _EventFormPage extends ConsumerStatefulWidget {
  final EventEntity? existing;

  const _EventFormPage({this.existing});

  @override
  ConsumerState<_EventFormPage> createState() => _EventFormPageState();
}

class _EventFormPageState extends ConsumerState<_EventFormPage> {
  late final ZekraStore _store;
  final _uuid = const Uuid();
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();

  DateTime _when = DateTime.now().add(const Duration(hours: 1));
  String _eventType = 'visit';
  String? _personUid;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _store = ref.read(zekraStoreProvider);
    final existing = widget.existing;
    if (existing != null) {
      _titleController.text = existing.title;
      _descriptionController.text = existing.description ?? '';
      _eventType = _eventTypes.contains(existing.eventType)
          ? existing.eventType
          : 'other';
      final parsed = DateTime.tryParse(existing.eventDate)?.toLocal();
      if (parsed != null) _when = parsed;
      _personUid = existing.person.target?.uid;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _pickWhen() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _when,
      firstDate: DateTime.now().subtract(const Duration(days: 365 * 2)),
      lastDate: DateTime.now().add(const Duration(days: 365 * 5)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_when),
    );
    if (time == null) return;
    setState(() {
      _when = DateTime(
        date.year, date.month, date.day, time.hour, time.minute,
      );
    });
  }

  Future<void> _save() async {
    if (_isSaving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _isSaving = true);

    // Refetch by uid on edit; a fresh entity with obxId=0 would collide.
    final widgetExisting = widget.existing;
    final EventEntity event;
    final String now = DateTime.now().toIso8601String();
    final descriptionText = _descriptionController.text.trim();
    if (widgetExisting != null) {
      final live = _store.getEventByUid(widgetExisting.uid) ?? widgetExisting;
      live.title = _titleController.text.trim();
      live.description = descriptionText.isEmpty ? null : descriptionText;
      live.eventDate = _when.toIso8601String();
      live.eventType = _eventType;
      live.updatedAt = now;
      event = live;
    } else {
      event = EventEntity(
        uid: 'evt_${_uuid.v4()}',
        title: _titleController.text.trim(),
        description: descriptionText.isEmpty ? null : descriptionText,
        eventDate: _when.toIso8601String(),
        eventType: _eventType,
        createdAt: now,
        updatedAt: now,
      );
    }
    event.person.target =
        _personUid == null ? null : _store.getPersonByUid(_personUid!);

    try {
      _store.putEvent(event);
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Couldn't save: $e")),
        );
      }
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final people = _store.listPeople().where((p) => !p.isSelf).toList();
    final isEdit = widget.existing != null;
    final whenLabel =
        '${_dateLabel(_when)} at ${_timeLabel(_when)}';

    return Scaffold(
      appBar: AppBar(title: Text(isEdit ? 'Edit event' : 'New event')),
      body: SafeArea(
        top: false,
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              TextFormField(
                controller: _titleController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Title',
                  hintText: 'Sarah is coming over, Dr. visit',
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Title is required' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _descriptionController,
                textCapitalization: TextCapitalization.sentences,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                  hintText: 'Anything the patient should know',
                ),
              ),
              const SizedBox(height: 16),
              ListTile(
                tileColor: theme.colorScheme.surfaceContainerHighest,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                leading: const Icon(Icons.calendar_today_outlined),
                title: const Text('When'),
                subtitle: Text(whenLabel),
                trailing: const Icon(Icons.edit_outlined),
                onTap: _pickWhen,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _eventType,
                decoration: const InputDecoration(labelText: 'Type'),
                items: [
                  for (final type in _eventTypes)
                    DropdownMenuItem(value: type, child: Text(type)),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _eventType = v);
                },
              ),
              const SizedBox(height: 24),
              Text('Who is involved (optional)',
                  style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              if (people.isEmpty)
                Text(
                  'No people in the graph yet.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Nobody specific'),
                      selected: _personUid == null,
                      onSelected: (s) {
                        if (s) setState(() => _personUid = null);
                      },
                    ),
                    for (final person in people)
                      ChoiceChip(
                        label: Text(person.name),
                        selected: _personUid == person.uid,
                        onSelected: (s) => setState(
                          () => _personUid = s ? person.uid : null,
                        ),
                      ),
                  ],
                ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _isSaving ? null : _save,
                icon: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save),
                label: Text(_isSaving
                    ? 'Saving…'
                    : (isEdit ? 'Save changes' : 'Create event')),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed:
                    _isSaving ? null : () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
