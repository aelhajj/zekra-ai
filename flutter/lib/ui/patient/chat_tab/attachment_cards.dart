import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../agent/tools.dart';
import '../memory_detail_screen.dart';
import '../person_detail_screen.dart';

/// Card-style preview of a single person resolved by `tell_me_about`.
///
/// Layout adapts to the photo count:
///   * 1 photo  — hero image at the top, name + relation below.
///   * 2 photos — side-by-side split-hero.
///   * 3+       — first photo big, the rest as a horizontal scroll strip;
///                a "+N" tile caps the visible strip if the gallery is
///                larger than [_stripVisible].
///
/// The whole card is wrapped in an [InkWell] — tapping anywhere opens
/// [PersonDetailScreen] for the full read-only view.
class PersonAttachmentCard extends StatelessWidget {
  static const int _stripVisible = 4;
  static const double _heroHeight = 180;
  static const double _splitHeight = 140;
  static const double stripThumb = 84;

  final PersonAttachment attachment;
  const PersonAttachmentCard({super.key, required this.attachment});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final photos = attachment.photoPaths;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PersonDetailScreen(attachment: attachment),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildPhotos(photos),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          attachment.personName,
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (attachment.personRelation != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            attachment.personRelation!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhotos(List<String> photos) {
    if (photos.length == 1) {
      return Hero(
        tag: attachment,
        child: _Photo(path: photos.first, height: _heroHeight),
      );
    }
    if (photos.length == 2) {
      return SizedBox(
        height: _splitHeight,
        child: Row(
          children: [
            Expanded(
              child: Hero(
                tag: attachment,
                child: _Photo(path: photos[0], height: _splitHeight),
              ),
            ),
            const SizedBox(width: 2),
            Expanded(
              child: _Photo(path: photos[1], height: _splitHeight),
            ),
          ],
        ),
      );
    }
    final visible = photos.take(_stripVisible).toList();
    final overflow = photos.length - visible.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: SizedBox(
        height: stripThumb,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: visible.length + (overflow > 0 ? 1 : 0),
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, index) {
            if (index < visible.length) {
              final photo = _Photo(
                path: visible[index],
                width: stripThumb,
                height: stripThumb,
              );
              // Only the first thumbnail Heroes — Flutter requires one source
              // per tag per route, and the detail screen Hero anchors on the
              // first photo (which becomes the 280px hero up top).
              return index == 0 ? Hero(tag: attachment, child: photo) : photo;
            }
            return _OverflowTile(count: overflow);
          },
        ),
      ),
    );
  }
}

/// Card-style preview of a single memory resolved by `tell_me_about`.
///
/// Hero photo on top (or skipped when the memory has none) with title +
/// optional date in the footer row. Tapping the card opens
/// [MemoryDetailScreen].
class MemoryAttachmentCard extends StatelessWidget {
  static const double _heroHeight = 180;

  final MemoryAttachment attachment;
  const MemoryAttachmentCard({super.key, required this.attachment});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MemoryDetailScreen(attachment: attachment),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (attachment.photoPath != null)
              Hero(
                tag: attachment,
                child: _Photo(path: attachment.photoPath!, height: _heroHeight),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                children: [
                  Icon(Icons.auto_stories, color: colors.primary, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          attachment.memoryTitle,
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (attachment.memoryDate != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            attachment.memoryDate!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Take me home" CTA bubble. Shows when `where_am_i` returns
/// `STEP=get_home`. Tap → opens the platform Maps app navigated to the saved
/// home address (Apple Maps on iOS, Google Maps navigation intent on
/// Android). Same URL pattern as the today_tab "directions home" tile.
class MapHomeAttachmentCard extends StatelessWidget {
  final MapHomeAttachment attachment;
  const MapHomeAttachmentCard({super.key, required this.attachment});

  Future<void> _openMaps(BuildContext context) async {
    final encoded = Uri.encodeComponent(attachment.homeAddress);
    final uri = Platform.isIOS
        ? Uri.parse('http://maps.apple.com/?daddr=$encoded&dirflg=w')
        : Uri.parse('google.navigation:q=$encoded&mode=w');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't open the map app — try again.")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final distance = attachment.distanceKm;
    final distanceLine = distance == null
        ? 'Tap to open the map home'
        : 'Home is about ${distance.toStringAsFixed(1)} km away — tap for the map';

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: colors.primaryContainer,
      child: InkWell(
        onTap: () => _openMaps(context),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.home_outlined, color: colors.onPrimaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Take me home',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      distanceLine,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.map_outlined, color: colors.onPrimaryContainer),
            ],
          ),
        ),
      ),
    );
  }
}

class CaregiverCallAttachmentCard extends StatelessWidget {
  final CaregiverCallAttachment attachment;
  const CaregiverCallAttachmentCard({super.key, required this.attachment});

  Future<void> _placeCall(BuildContext context) async {
    // Strip everything that's not digits or '+' so the tel: URI parses
    // cleanly even if the caregiver typed parens/dashes/spaces at onboarding.
    final cleaned = attachment.phone.replaceAll(RegExp(r'[^\d+]'), '');
    if (cleaned.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('The saved caregiver number looks empty.'),
          ),
        );
      }
      return;
    }
    final uri = Uri(scheme: 'tel', path: cleaned);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("Couldn't open the dialler — try $cleaned manually."),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = attachment.caregiverName?.trim();
    final hasName = name != null && name.isNotEmpty;
    final title = hasName ? 'Call $name' : 'Call your caregiver';

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: colors.errorContainer,
      child: InkWell(
        onTap: () => _placeCall(context),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.phone_in_talk, color: colors.onErrorContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.onErrorContainer,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      attachment.phone,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onErrorContainer,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios,
                size: 16,
                color: colors.onErrorContainer,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Photo extends StatelessWidget {
  final String path;
  final double? width;
  final double? height;
  const _Photo({required this.path, this.width, this.height});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.file(
        File(path),
        width: width ?? double.infinity,
        height: height,
        fit: BoxFit.cover,
      ),
    );
  }
}

class _OverflowTile extends StatelessWidget {
  final int count;
  const _OverflowTile({required this.count});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: PersonAttachmentCard.stripThumb,
      height: PersonAttachmentCard.stripThumb,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
      ),
      alignment: Alignment.center,
      child: Text(
        '+$count',
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
