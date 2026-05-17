import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/zekra_providers.dart';
import '../../data/zekra_store.dart';
import '../../models/entities.dart';
import '../../services/notification_service.dart';

/// Caregiver-only screen. Lists every [ReminderEntity] split into Pending /
/// Done and lets the caregiver create, edit, mark done, or delete them.
///
/// Notifications stay in lock-step with the store: every save schedules a
/// fresh local notification (cancelling the prior one for edits), and every
/// done/delete cancels it. The patient-side [`today_tab.dart`] reads the
/// same `ReminderEntity` rows via [ZekraStore.listReminders].
class RemindersScreen extends ConsumerStatefulWidget {
  const RemindersScreen({super.key});

  @override
  ConsumerState<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends ConsumerState<RemindersScreen> {
  late final ZekraStore _store;
  final _scheduler = NotificationService.instance;

  @override
  void initState() {
    super.initState();
    _store = ref.read(zekraStoreProvider);
  }

  Future<void> _addReminder() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const _ReminderFormPage()),
    );
  }

  Future<void> _editReminder(ReminderEntity reminder) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => _ReminderFormPage(existing: reminder)),
    );
  }

  Future<void> _toggleDone(ReminderEntity reminder) async {
    // Refetch by uid so we never mutate the watched-stream object — the stream
    // re-emits fresh ReminderEntities each tick.
    final live = _store.getReminderByUid(reminder.uid);
    if (live == null) return;
    if (live.done) {
      // Schedule FIRST, then persist. If scheduling fails we keep the DB
      // marked done so the notification and the store stay in lock-step.
      live.done = false;
      live.updatedAt = DateTime.now().toIso8601String();
      if (live.triggerAt != null) {
        try {
          await _scheduler.scheduleReminder(live);
        } on ReminderScheduleException catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Couldn't reschedule: ${e.message}")),
          );
          return;
        }
      }
      _store.putReminder(live);
    } else {
      await _store.markReminderDone(live.uid, scheduler: _scheduler);
    }
  }

  Future<void> _deleteReminder(ReminderEntity reminder) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete reminder?'),
        content: Text('"${reminder.title}" will be removed.'),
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
    await _scheduler.cancelReminder(reminder.uid);
    _store.deleteReminder(reminder.uid);
  }

  List<ReminderEntity> _sortByTrigger(List<ReminderEntity> reminders) {
    reminders.sort((a, b) {
      final aTrigger = a.triggerAt;
      final bTrigger = b.triggerAt;
      if (aTrigger == null && bTrigger == null) {
        return b.createdAt.compareTo(a.createdAt);
      }
      if (aTrigger == null) return 1;
      if (bTrigger == null) return -1;
      return aTrigger.compareTo(bTrigger);
    });
    return reminders;
  }


  @override
  Widget build(BuildContext context) {
    final all = ref.watch(allRemindersProvider).value ?? const [];
    final pending = dedupePendingMedicationReminders(
      _sortByTrigger(all.where((r) => !r.done).toList()),
    );
    final done = all.where((r) => r.done).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    return Scaffold(
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: FilledButton.icon(
                onPressed: _addReminder,
                icon: const Icon(Icons.add_alarm),
                label: const Text('Add reminder'),
              ),
            ),
            if (pending.isEmpty && done.isEmpty)
              const Expanded(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'No reminders yet.\n'
                      'Tap "Add reminder" to create freeform todos or '
                      'medication-linked reminders.',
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
                    if (pending.isNotEmpty) ...[
                      _SectionHeader(label: 'Pending', count: pending.length),
                      for (final reminder in pending)
                        _ReminderTile(
                          reminder: reminder,
                          onTap: () => _editReminder(reminder),
                          onToggle: () => _toggleDone(reminder),
                          onDelete: () => _deleteReminder(reminder),
                        ),
                    ],
                    if (done.isNotEmpty) ...[
                      _SectionHeader(label: 'Done', count: done.length),
                      for (final reminder in done)
                        _ReminderTile(
                          reminder: reminder,
                          onTap: () => _editReminder(reminder),
                          onToggle: () => _toggleDone(reminder),
                          onDelete: () => _deleteReminder(reminder),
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

  const _SectionHeader({required this.label, required this.count});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Text(
        '$label · $count',
        style: theme.textTheme.titleMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _ReminderTile extends StatefulWidget {
  final ReminderEntity reminder;
  final VoidCallback onTap;
  final VoidCallback onToggle;
  final VoidCallback onDelete;

  const _ReminderTile({
    required this.reminder,
    required this.onTap,
    required this.onToggle,
    required this.onDelete,
  });

  @override
  State<_ReminderTile> createState() => _ReminderTileState();
}

class _ReminderTileState extends State<_ReminderTile> {
  /// Bumped each time the caregiver taps the toggle, so flutter_animate
  /// re-runs the pulse + tint flash. Wrapping with `Animate(key: ...)` is
  /// the canonical way to retrigger a one-shot animation.
  int _pulse = 0;

  void _handleToggle() {
    HapticFeedback.lightImpact();
    setState(() => _pulse += 1);
    widget.onToggle();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reminder = widget.reminder;
    return Animate(
      key: ValueKey(_pulse),
      effects: [
        // Soft green-tinted glow + gentle scale pulse on toggle.
        TintEffect(
          duration: 600.ms,
          color: theme.colorScheme.primary.withValues(alpha: 0.22),
          curve: Curves.easeOut,
        ),
        ScaleEffect(
          duration: 220.ms,
          begin: const Offset(1, 1),
          end: const Offset(1.02, 1.02),
          curve: Curves.easeOut,
        ),
        ScaleEffect(
          delay: 220.ms,
          duration: 220.ms,
          begin: const Offset(1.02, 1.02),
          end: const Offset(1, 1),
          curve: Curves.easeOutBack,
        ),
      ],
      child: Card(
        child: ListTile(
          leading: IconButton(
            icon: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: animation,
                child: FadeTransition(opacity: animation, child: child),
              ),
              child: Icon(
                reminder.done
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked,
                key: ValueKey(reminder.done),
                color: reminder.done
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outline,
              ),
            ),
            tooltip: reminder.done ? 'Mark not done' : 'Mark done',
            onPressed: _handleToggle,
          ),
          title: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 220),
            style: theme.textTheme.titleMedium!.copyWith(
              decoration:
                  reminder.done ? TextDecoration.lineThrough : null,
              color: reminder.done
                  ? theme.colorScheme.onSurfaceVariant
                  : theme.colorScheme.onSurface,
            ),
            child: Text(reminder.title),
          ),
          subtitle: Text(_subtitleFor(reminder)),
          trailing: IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: widget.onDelete,
          ),
          onTap: widget.onTap,
        ),
      ),
    );
  }

  String _subtitleFor(ReminderEntity reminder) {
    final parts = <String>[reminder.category];
    final triggerAt = reminder.triggerAt;
    if (triggerAt != null) {
      final dt = DateTime.tryParse(triggerAt);
      parts.add(dt != null ? _formatTrigger(dt) : triggerAt);
    } else {
      parts.add('no time');
    }
    if (reminder.content.isNotEmpty) parts.add(reminder.content);
    return parts.join(' · ');
  }
}

String _formatTrigger(DateTime dt) {
  final local = dt.toLocal();
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '${months[local.month - 1]} ${local.day} · $hh:$mm';
}

// ─── Form page (create + edit) ──────────────────────────────────────────────

const _categories = ['todo', 'appointment', 'medication', 'event'];

class _ReminderFormPage extends ConsumerStatefulWidget {
  final ReminderEntity? existing;

  const _ReminderFormPage({this.existing});

  @override
  ConsumerState<_ReminderFormPage> createState() => _ReminderFormPageState();
}

class _ReminderFormPageState extends ConsumerState<_ReminderFormPage> {
  late final ZekraStore _store;
  final _scheduler = NotificationService.instance;
  final _uuid = const Uuid();
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _contentController = TextEditingController();

  String _category = 'todo';
  DateTime? _triggerDateTime;
  String? _selectedPersonUid;
  String? _selectedMedScheduleUid;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _store = ref.read(zekraStoreProvider);
    final existing = widget.existing;
    if (existing != null) {
      _titleController.text = existing.title;
      _contentController.text = existing.content;
      _category = existing.category;
      final triggerAt = existing.triggerAt;
      if (triggerAt != null) _triggerDateTime = DateTime.tryParse(triggerAt);
      if (existing.person.targetId != 0) {
        _selectedPersonUid = existing.person.target?.uid;
      }
      if (existing.medSchedule.targetId != 0) {
        _selectedMedScheduleUid = existing.medSchedule.target?.uid;
      }
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _contentController.dispose();
    super.dispose();
  }

  Future<void> _pickTrigger() async {
    final now = DateTime.now();
    final initial = _triggerDateTime ?? now.add(const Duration(hours: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 365 * 2)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) return;
    setState(() {
      _triggerDateTime = DateTime(
        date.year, date.month, date.day, time.hour, time.minute,
      );
    });
  }

  Future<void> _save() async {
    if (_isSaving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _isSaving = true);

    // On edit, refetch the live row by uid so the obxId is current — building
    // a fresh ReminderEntity(obxId=0) with the same unique uid would throw
    // UniqueViolationException, surfaced silently as a snackbar. On create,
    // construct a new entity.
    final widgetExisting = widget.existing;
    final ReminderEntity reminder;
    final String now = DateTime.now().toIso8601String();
    if (widgetExisting != null) {
      final live = _store.getReminderByUid(widgetExisting.uid) ?? widgetExisting;
      live.title = _titleController.text.trim();
      live.content = _contentController.text.trim();
      live.triggerAt = _triggerDateTime?.toIso8601String();
      live.category = _category;
      live.updatedAt = now;
      reminder = live;
    } else {
      reminder = ReminderEntity(
        uid: 'rem_${_uuid.v4()}',
        title: _titleController.text.trim(),
        content: _contentController.text.trim(),
        triggerAt: _triggerDateTime?.toIso8601String(),
        category: _category,
        createdAt: now,
        updatedAt: now,
      );
    }
    final uid = reminder.uid;

    final personUid = _selectedPersonUid;
    reminder.person.target =
        personUid == null ? null : _store.getPersonByUid(personUid);
    final medUid = _selectedMedScheduleUid;
    reminder.medSchedule.target =
        medUid == null ? null : _store.getMedScheduleByUid(medUid);

    try {
      // Cancel any prior schedule before re-scheduling — the uid is stable
      // across edits, so a stale notification would fire alongside the new one.
      await _scheduler.cancelReminder(uid);
      _store.putReminder(reminder);
      if (!reminder.done && reminder.triggerAt != null) {
        await _scheduler.scheduleReminder(reminder);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Couldn\'t save: $e')),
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
    final people = _store.listPeople();
    final schedules = _store.listAllSchedules();
    final isEdit = widget.existing != null;

    return Scaffold(
      appBar: AppBar(title: Text(isEdit ? 'Edit reminder' : 'New reminder')),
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
                  hintText: 'Take walk, doctor appointment',
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Title is required' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _contentController,
                textCapitalization: TextCapitalization.sentences,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                  hintText: 'Bring blood pressure log',
                ),
              ),
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.schedule),
                  title: Text(
                    _triggerDateTime != null
                        ? _formatTrigger(_triggerDateTime!)
                        : 'No specific time (freeform todo)',
                  ),
                  trailing: Wrap(
                    children: [
                      if (_triggerDateTime != null)
                        IconButton(
                          icon: const Icon(Icons.clear),
                          tooltip: 'Clear time',
                          onPressed: () =>
                              setState(() => _triggerDateTime = null),
                        ),
                      IconButton(
                        icon: const Icon(Icons.edit_calendar),
                        onPressed: _pickTrigger,
                      ),
                    ],
                  ),
                  onTap: _pickTrigger,
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  for (final c in _categories)
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: (v) => setState(() => _category = v ?? 'todo'),
              ),
              if (people.isNotEmpty) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<String?>(
                  initialValue: _selectedPersonUid,
                  decoration: const InputDecoration(
                    labelText: 'For whom (optional)',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('— nobody specific —'),
                    ),
                    for (final p in people)
                      DropdownMenuItem(value: p.uid, child: Text(p.name)),
                  ],
                  onChanged: (v) => setState(() => _selectedPersonUid = v),
                ),
              ],
              if (schedules.isNotEmpty) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<String?>(
                  initialValue: _selectedMedScheduleUid,
                  decoration: const InputDecoration(
                    labelText: 'Linked medication (optional)',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('— none —'),
                    ),
                    for (final s in schedules)
                      DropdownMenuItem(
                        value: s.uid,
                        child: Text('${s.medication} ${s.dosage}'),
                      ),
                  ],
                  onChanged: (v) =>
                      setState(() => _selectedMedScheduleUid = v),
                ),
              ],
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
                label: Text(
                  _isSaving
                      ? 'Saving…'
                      : (isEdit ? 'Save changes' : 'Create reminder'),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              const SizedBox(height: 24),
              Text(
                'Reminders with a future time fire a local notification on '
                "the patient's phone. Freeform todos (no time) just appear in "
                "the patient's Today list.",
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
