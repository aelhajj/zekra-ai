import 'dart:io';

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../agent/tool_attachments.dart';
import '../../main.dart';
import '../../models/entities.dart';
import '../../services/tts_service.dart';
import '../shared/theme.dart';
import 'person_detail_screen.dart';

/// Patient-facing read-only view of a memory resolved by `tell_me_about`.
///
/// Pushed from the chat tab when the patient taps a [MemoryAttachment]
/// card, and also reachable transitively from [PersonDetailScreen] (a
/// memory list tile drills in here). Re-queries the store via [memoryUid]
/// so the people list stays current as the caregiver edits the graph.
class MemoryDetailScreen extends StatefulWidget {
  final MemoryAttachment attachment;

  const MemoryDetailScreen({super.key, required this.attachment});

  @override
  State<MemoryDetailScreen> createState() => _MemoryDetailScreenState();
}

class _MemoryDetailScreenState extends State<MemoryDetailScreen> {
  final _tts = TtsService();
  bool _speaking = false;

  @override
  void dispose() {
    _tts.stop();
    super.dispose();
  }

  String _composeNarrative(List<PersonEntity> people) {
    final a = widget.attachment;
    final parts = <String>[a.memoryTitle];
    if (a.memoryDate != null && a.memoryDate!.isNotEmpty) {
      parts.add(_humanDate(a.memoryDate!));
    }
    if (a.memoryDescription.isNotEmpty) parts.add(a.memoryDescription);
    if (people.isNotEmpty) {
      final names = people.map((p) => p.name.split(' ').first).toList();
      if (names.length == 1) {
        parts.add('With ${names.first}.');
      } else if (names.length == 2) {
        parts.add('With ${names[0]} and ${names[1]}.');
      } else {
        parts.add(
            'With ${names.take(names.length - 1).join(', ')}, and ${names.last}.');
      }
    }
    return parts.join('. ').replaceAll('..', '.');
  }

  Future<void> _toggleSpeak(List<PersonEntity> people) async {
    if (_speaking) {
      await _tts.stop();
      if (mounted) setState(() => _speaking = false);
      return;
    }
    if (mounted) setState(() => _speaking = true);
    await _tts.speak(_composeNarrative(people));
    if (mounted) setState(() => _speaking = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final memory = zekraStore.getMemoryByUid(widget.attachment.memoryUid);
    final people = memory?.people.toList() ?? const <PersonEntity>[];

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.attachment.memoryTitle),
        actions: [
          IconButton(
            iconSize: 28,
            tooltip: _speaking ? 'Stop reading' : 'Read this aloud',
            onPressed: () => _toggleSpeak(people),
            icon: Icon(
              _speaking
                  ? PhosphorIconsFill.stopCircle
                  : PhosphorIconsDuotone.speakerHigh,
              color: colors.primary,
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (widget.attachment.photoPath != null) ...[
              Hero(
                tag: widget.attachment,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.file(
                    File(widget.attachment.photoPath!),
                    height: 280,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              gapMedium,
            ],
            Text(widget.attachment.memoryTitle,
                style: theme.textTheme.headlineMedium),
            if (widget.attachment.memoryDate != null) ...[
              const SizedBox(height: 4),
              Text(
                _humanDate(widget.attachment.memoryDate!),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colors.primary,
                ),
              ),
            ],
            if (widget.attachment.memoryDescription.isNotEmpty) ...[
              gapMedium,
              Text(
                widget.attachment.memoryDescription,
                style: theme.textTheme.bodyLarge,
              ),
            ],
            if (people.isNotEmpty) ...[
              gapLarge,
              Text('With', style: theme.textTheme.titleLarge),
              gapSmall,
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final person in people)
                    _PersonChip(person: person),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _humanDate(String iso) {
  final d = DateTime.tryParse(iso);
  if (d == null) return iso;
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'
  ];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

class _PersonChip extends StatelessWidget {
  final PersonEntity person;
  const _PersonChip({required this.person});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final attachment = _attachmentFor(person);
    final thumb =
        attachment.photoPaths.isEmpty ? null : attachment.photoPaths.first;

    final avatar = ClipOval(
      child: thumb != null
          ? Image.file(File(thumb), width: 36, height: 36, fit: BoxFit.cover)
          : Container(
              width: 36,
              height: 36,
              color: colors.primaryContainer,
              alignment: Alignment.center,
              child: Text(
                person.name.isEmpty ? '?' : person.name[0],
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colors.onPrimaryContainer,
                ),
              ),
            ),
    );

    return InkWell(
      borderRadius: BorderRadius.circular(28),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PersonDetailScreen(attachment: attachment),
        ),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
        decoration: BoxDecoration(
          color: colors.secondaryContainer,
          borderRadius: BorderRadius.circular(28),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Only the chips that actually have a photo can Hero — without a
            // photo there's nothing to fly into the 280px detail hero.
            thumb != null ? Hero(tag: attachment, child: avatar) : avatar,
            const SizedBox(width: 8),
            Text(person.name, style: theme.textTheme.titleMedium),
          ],
        ),
      ),
    );
  }
}

PersonAttachment _attachmentFor(PersonEntity person) {
  final seen = <String>{};
  final paths = <String>[];
  for (final face in person.faceDetections) {
    final photo = face.photo.target;
    if (photo == null) continue;
    if (!seen.add(photo.uid)) continue;
    paths.add(photo.filePath);
  }
  return PersonAttachment(
    personUid: person.uid,
    personName: person.name,
    personRelation: person.relationship.isEmpty ? null : person.relationship,
    personDescription:
        (person.description ?? '').isEmpty ? null : person.description,
    photoPaths: paths,
  );
}
