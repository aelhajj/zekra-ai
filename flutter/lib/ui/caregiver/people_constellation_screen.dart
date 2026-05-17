import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/zekra_providers.dart';
import '../../models/entities.dart';
import '../../vision/relations.dart';
import '../shared/gradient_avatar.dart';
import 'people_graph_screen.dart' show PersonSheet;

/// Family view rendered as a slow-drifting constellation: SELF at the centre,
/// related people on concentric rings sized by their richness in the KG (photo
/// count + memory count). Edges glow between related stars.
///
/// Replaces the Buchheim tree in the People Hub "Family view" tab. The tree
/// is still available via the non-embedded [PeopleGraphScreen] when needed
/// for kinship-precise inspection — this view is for the at-a-glance
/// "who is in this person's life" picture that judges and caregivers both
/// scan in two seconds.
class PeopleConstellationScreen extends ConsumerWidget {
  const PeopleConstellationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncSnapshot = ref.watch(relationGraphSnapshotProvider);
    return asyncSnapshot.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Failed to load People: $e')),
      data: (snapshot) {
        if (snapshot.selfUid == null) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                "Patient profile isn't set up yet.",
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return _Constellation(
          snapshot: snapshot,
          onTapPerson: (p) => showDialog<void>(
            context: context,
            builder: (_) => PersonSheet(person: p),
          ),
        );
      },
    );
  }
}

// ─── Layout ──────────────────────────────────────────────────────────────────

class _Star {
  final PersonEntity person;
  final int ring; // 0 = SELF, 1 = inner (spouse/sibling/parent/child), 2 = extended, 3 = nonKin
  final double angle; // radians, 0=right, -π/2=up, π/2=down
  final double size; // base diameter
  final String relationLabel;
  final String? thumbnailPath; // face crop, when available
  _Star({
    required this.person,
    required this.ring,
    required this.angle,
    required this.size,
    required this.relationLabel,
    this.thumbnailPath,
  });
}

class _Edge {
  final String fromUid;
  final String toUid;
  final String relationType;
  _Edge(this.fromUid, this.toUid, this.relationType);
}

// Spatial encoding: each kinship label maps to a (ring, baseAngle) where
// baseAngle is in radians in screen coords (0 = right, -π/2 = up, π/2 = down).
// People with the same label spread within ±π/4 of their base — this is what
// turns the screen from "abstract starfield" into "family at a glance".
//
// Generations stack vertically: parents above SELF, children below; spouses
// to the right; siblings to the left. In-laws and extended branches sit on
// the appropriate side at a wider radius.
class _Slot {
  final int ring;
  final double baseAngle;
  const _Slot(this.ring, this.baseAngle);
}

const double _up = -math.pi / 2;
const double _down = math.pi / 2;
const double _right = 0.0;
const double _left = math.pi;
const double _upLeft = -3 * math.pi / 4;
const double _upRight = -math.pi / 4;
const double _downLeft = 3 * math.pi / 4;
const double _downRight = math.pi / 4;

_Slot _slotFor(String label) {
  switch (label) {
    case 'you':
      return const _Slot(0, 0);
    // ── Inner ring: immediate family with strong spatial meaning ──
    case 'wife':
    case 'husband':
    case 'spouse':
      return const _Slot(1, _right);
    case 'mother':
    case 'father':
    case 'parent':
      return const _Slot(1, _up);
    case 'daughter':
    case 'son':
    case 'child':
      return const _Slot(1, _down);
    case 'sister':
    case 'brother':
    case 'sibling':
      return const _Slot(1, _left);
    // ── Outer ring: extended family branches off in the right direction ──
    case 'grandmother':
    case 'grandfather':
    case 'grandparent':
      return const _Slot(2, _up); // further up than parents
    case 'mother-in-law':
    case 'father-in-law':
    case 'parent-in-law':
      return const _Slot(2, _upRight); // upper right — parents-via-spouse
    case 'aunt':
    case 'uncle':
    case 'aunt/uncle':
      return const _Slot(2, _upLeft); // upper left — parents' siblings
    case 'sister-in-law':
    case 'brother-in-law':
    case 'sibling-in-law':
      return const _Slot(2, _downRight);
    case 'granddaughter':
    case 'grandson':
    case 'grandchild':
      return const _Slot(2, _down); // further down than children
    case 'daughter-in-law':
    case 'son-in-law':
    case 'child-in-law':
      return const _Slot(2, _downRight);
    case 'niece':
    case 'nephew':
    case 'niece/nephew':
      return const _Slot(2, _downLeft);
    // ── Non-kin (doctor, friend, caregiver, neighbor): outer ring, bottom ──
    default:
      return const _Slot(3, _down);
  }
}

/// Relation-aware layout. Each person's kinship label maps to a (ring,
/// baseAngle) slot; people sharing a slot spread within ±π/4 of the base.
/// Deterministic so the same family always lays out the same way.
List<_Star> _layout(RelationGraphSnapshot snapshot) {
  final selfUid = snapshot.selfUid;
  if (selfUid == null) return const [];
  final self = snapshot.peopleByUid[selfUid]!;

  // Group by slot (ring + baseAngle).
  final bySlot = <String, List<(PersonEntity, String, _Slot)>>{};
  for (final p in snapshot.peopleByUid.values) {
    if (p.uid == selfUid) continue;
    final label = describeRelationToSelf(p.uid, snapshot);
    final slot = _slotFor(label);
    final key = '${slot.ring}:${slot.baseAngle.toStringAsFixed(4)}';
    bySlot.putIfAbsent(key, () => []).add((p, label, slot));
  }
  for (final bucket in bySlot.values) {
    bucket.sort((a, b) => a.$1.name.compareTo(b.$1.name));
  }

  double sizeFor(PersonEntity p, {required bool isSelf}) {
    if (isSelf) return 84;
    final richness = p.faceDetections.length + p.memories.length;
    return 36 + (richness.clamp(0, 8) * 3);
  }

  String? thumbFor(PersonEntity p) {
    if (p.faceDetections.isEmpty) return null;
    final t = p.faceDetections.first.thumbnailPath;
    return t.isEmpty ? null : t;
  }

  final stars = <_Star>[
    _Star(
      person: self,
      ring: 0,
      angle: 0,
      size: sizeFor(self, isSelf: true),
      relationLabel: 'you',
      thumbnailPath: thumbFor(self),
    ),
  ];

  for (final bucket in bySlot.values) {
    final n = bucket.length;
    final slot = bucket.first.$3;
    const spreadHalf = math.pi / 4; // ±45° around the base direction
    for (var i = 0; i < n; i++) {
      final (p, label, _) = bucket[i];
      // Centre a single member exactly on the base; for n>1, fan them within
      // the slot's arc.
      final t = n == 1 ? 0.0 : (i / (n - 1)) - 0.5; // -0.5..0.5
      final theta = slot.baseAngle + t * 2 * spreadHalf;
      stars.add(_Star(
        person: p,
        ring: slot.ring,
        angle: theta,
        size: sizeFor(p, isSelf: false),
        relationLabel: label,
        thumbnailPath: thumbFor(p),
      ));
    }
  }
  return stars;
}

List<_Edge> _edgesFor(RelationGraphSnapshot snapshot, Set<String> visibleUids) {
  final edges = <_Edge>[];
  final seen = <String>{};
  for (final r in snapshot.relationships) {
    final from = r.fromPerson.target?.uid;
    final to = r.toPerson.target?.uid;
    if (from == null || to == null) continue;
    if (!visibleUids.contains(from) || !visibleUids.contains(to)) continue;
    // Dedupe undirected edges (spouse, sibling) regardless of arg order.
    final ordered = [from, to]..sort();
    final key = '${ordered[0]}|${ordered[1]}|${r.relationType}';
    if (seen.contains(key)) continue;
    seen.add(key);
    edges.add(_Edge(from, to, r.relationType));
  }
  return edges;
}

// ─── Widget ──────────────────────────────────────────────────────────────────

class _Constellation extends StatefulWidget {
  final RelationGraphSnapshot snapshot;
  final void Function(PersonEntity) onTapPerson;
  const _Constellation({required this.snapshot, required this.onTapPerson});

  @override
  State<_Constellation> createState() => _ConstellationState();
}

class _ConstellationState extends State<_Constellation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drift;

  // Cached layout — recomputed when the snapshot identity changes.
  late List<_Star> _stars;
  late List<_Edge> _edges;
  String? _highlightedUid;

  // Per-star deterministic drift phase (seeded by uid hash) — every star
  // wobbles on its own beat so the whole field breathes rather than moving
  // in lockstep.
  late Map<String, double> _driftPhase;

  @override
  void initState() {
    super.initState();
    _drift = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat();
    _recompute();
  }

  @override
  void didUpdateWidget(covariant _Constellation old) {
    super.didUpdateWidget(old);
    if (!identical(old.snapshot, widget.snapshot)) _recompute();
  }

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  void _recompute() {
    _stars = _layout(widget.snapshot);
    _edges = _edgesFor(
      widget.snapshot,
      {for (final s in _stars) s.person.uid},
    );
    _driftPhase = {
      for (final s in _stars)
        s.person.uid:
            (s.person.uid.codeUnits.fold<int>(0, (a, b) => a + b) % 360) *
                math.pi /
                180,
    };
  }

  // Per-ring radii as a fraction of the canvas half-extent. With the new
  // relation-aware layout each kinship type lives in a fixed direction, so
  // we just need three distance bands: self, immediate family, extended.
  // Ring 3 (non-kin) sits just inside ring 2.
  static const _ringWeights = [0.0, 0.55, 0.92, 0.88];
  static const _driftAmplitude = 4.0;
  // Padding so labels don't clip the canvas edge.
  static const _labelPadding = 72.0;

  /// Elliptical layout — uses the canvas's own aspect so tall phones get
  /// more vertical separation between parents (above) and children (below).
  Offset _positionFor(_Star star, Size area, double t) {
    final centre = Offset(area.width / 2, area.height / 2);
    if (star.ring == 0) return centre;
    final rxBase = (area.width / 2) - _labelPadding;
    final ryBase = (area.height / 2) - _labelPadding;
    final weight = _ringWeights[star.ring.clamp(0, _ringWeights.length - 1)];
    final rx = rxBase * weight;
    final ry = ryBase * weight;
    final phase = _driftPhase[star.person.uid] ?? 0;
    final wobbleX = math.cos(2 * math.pi * t + phase) * _driftAmplitude;
    final wobbleY = math.sin(2 * math.pi * t + phase * 1.7) * _driftAmplitude;
    return centre +
        Offset(math.cos(star.angle) * rx + wobbleX,
            math.sin(star.angle) * ry + wobbleY);
  }

  @override
  Widget build(BuildContext context) {
    // Soft radial wash matching caregiverGradient — same family as the
    // rest of the caregiver shell. A subtle spotlight in the centre
    // anchors the eye on SELF. Brightness-aware so dark mode doesn't
    // strand a cream wash inside an otherwise dark shell.
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          radius: 1.0,
          colors: isDark
              ? const [
                  Color(0xFF3A3447), // raised aubergine spot
                  Color(0xFF272229), // mantle outer
                ]
              : const [
                  Color(0xFFFBF6EF), // bright warm cream spot
                  Color(0xFFEBE2EA), // dusty blush outer
                ],
        ),
      ),
      child: InteractiveViewer(
        minScale: 0.8,
        maxScale: 2.5,
        // Tight boundary — the field already fits the canvas by construction
        // via _ringWeights * canvas-half-extent. Letting the user pan into
        // empty space made the field look "broken on the sides" on narrow
        // phones (user feedback 2026-05-15).
        boundaryMargin: const EdgeInsets.all(40),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final area = Size(constraints.maxWidth, constraints.maxHeight);
            return AnimatedBuilder(
              animation: _drift,
              builder: (context, _) {
                final t = _drift.value;
                final positions = <String, Offset>{
                  for (final s in _stars)
                    s.person.uid: _positionFor(s, area, t),
                };
                return Stack(
                  children: [
                    // Star-field background — faint random pinpricks for depth.
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _StarFieldPainter(t: t),
                      ),
                    ),
                    // Edges painter behind avatars.
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _EdgesPainter(
                          edges: _edges,
                          positions: positions,
                          highlightedUid: _highlightedUid,
                        ),
                      ),
                    ),
                    // Avatars.
                    for (final star in _stars)
                      _StarAvatar(
                        star: star,
                        position: positions[star.person.uid]!,
                        highlighted: _highlightedUid == star.person.uid ||
                            _highlightedUid == null,
                        onTap: () => widget.onTapPerson(star.person),
                        onHover: (hovered) => setState(() =>
                            _highlightedUid = hovered ? star.person.uid : null),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _StarAvatar extends StatelessWidget {
  final _Star star;
  final Offset position;
  final bool highlighted;
  final VoidCallback onTap;
  final ValueChanged<bool> onHover;
  const _StarAvatar({
    required this.star,
    required this.position,
    required this.highlighted,
    required this.onTap,
    required this.onHover,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isSelf = star.ring == 0;
    // Warm gold glow around SELF; soft primary halo on other stars — both
    // read on the cream background without going neon.
    final glow = isSelf
        ? const Color(0xFFE8A86A)
        : theme.colorScheme.primary;
    final size = star.size;
    return Positioned(
      left: position.dx - size / 2,
      top: position.dy - size / 2 - 8,
      child: MouseRegion(
        onEnter: (_) => onHover(true),
        onExit: (_) => onHover(false),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 220),
          opacity: highlighted ? 1.0 : 0.55,
          child: GestureDetector(
            onTap: onTap,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: glow.withValues(alpha: isSelf ? 0.45 : 0.18),
                        blurRadius: isSelf ? 24 : 12,
                        spreadRadius: isSelf ? 2 : 0,
                      ),
                    ],
                  ),
                  child: ClipOval(
                    // Face thumbnail when ArcFace has captured one;
                    // otherwise fall back to a gradient initial avatar so
                    // every node still reads at a glance.
                    child: star.thumbnailPath != null &&
                            File(star.thumbnailPath!).existsSync()
                        ? Image.file(
                            File(star.thumbnailPath!),
                            width: size,
                            height: size,
                            fit: BoxFit.cover,
                          )
                        : GradientAvatar(
                            seed: star.person.name, size: size),
                  ),
                ),
                const SizedBox(height: 6),
                // Two-line pill: name on top, kinship label underneath so the
                // caregiver can read "Robert · husband" / "Catherine ·
                // daughter" without having to mentally walk the graph.
                // Brightness-aware: cream wash washes out a white pill in
                // light mode, dark canvas needs a non-glaring tone in dark.
                Builder(builder: (context) {
                  final isDark = theme.brightness == Brightness.dark;
                  final pillFill = isDark
                      ? const Color(0xFF3A3442) // dark Surface0
                      : Colors.white;
                  final pillBorder = isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : const Color(0xFF8A6FA5).withValues(alpha: 0.18);
                  final nameColor = isDark
                      ? const Color(0xFFEDE5F0)
                      : const Color(0xFF2E1B3F);
                  final relColor = isDark
                      ? const Color(0xFFC0AECE)
                      : const Color(0xFF6B4E8C);
                  return Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: pillFill,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: pillBorder, width: 1),
                      boxShadow: [
                        BoxShadow(
                          color: theme.colorScheme.primary
                              .withValues(alpha: isDark ? 0.0 : 0.10),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          star.person.name.split(' ').first,
                          style: TextStyle(
                            color: nameColor,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                          ),
                        ),
                        if (star.ring != 0 &&
                            star.relationLabel.isNotEmpty &&
                            star.relationLabel != 'family' &&
                            star.relationLabel != 'unknown')
                          Text(
                            star.relationLabel,
                            style: TextStyle(
                              color: relColor,
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              fontStyle: FontStyle.italic,
                              height: 1.15,
                            ),
                          ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EdgesPainter extends CustomPainter {
  final List<_Edge> edges;
  final Map<String, Offset> positions;
  final String? highlightedUid;

  _EdgesPainter({
    required this.edges,
    required this.positions,
    required this.highlightedUid,
  });

  // Relation hue palette tuned for the LIGHT cream→blush wash — saturated
  // enough to read against the bright background, soft enough to feel like
  // a colour-coded family map rather than a network diagram.
  static const _hues = <String, Color>{
    'parent': Color(0xFFC8862F), // honey
    'sibling': Color(0xFF3F84B8), // dusty teal
    'spouse': Color(0xFFC65A86), // rose
    'friend': Color(0xFF4F9E69), // sage
    'doctor': Color(0xFF7A5DBE), // lavender
    'caregiver': Color(0xFFB85A3D), // burnt peach
    'neighbor': Color(0xFF6B9355), // moss
  };

  @override
  void paint(Canvas canvas, Size size) {
    for (final e in edges) {
      final a = positions[e.fromUid];
      final b = positions[e.toUid];
      if (a == null || b == null) continue;
      final highlighted = highlightedUid == null ||
          highlightedUid == e.fromUid ||
          highlightedUid == e.toUid;
      final base = _hues[e.relationType] ?? const Color(0xFF6B4E8C);
      final paint = Paint()
        ..color = base.withValues(alpha: highlighted ? 0.5 : 0.18)
        ..strokeWidth = highlighted ? 1.4 : 0.9
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(a, b, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _EdgesPainter old) =>
      old.positions != positions || old.highlightedUid != highlightedUid;
}

/// Soft drifting dust on the light cream wash. Deterministic positions so
/// they don't reshuffle every frame; alpha twinkles slowly to give depth.
/// Replaces the dark-theme pinprick stars — same role, light-theme paint.
class _StarFieldPainter extends CustomPainter {
  final double t;
  _StarFieldPainter({required this.t});

  static const _count = 60;
  static const _dust = Color(0xFFB4A6BD); // muted dusty mauve

  @override
  void paint(Canvas canvas, Size size) {
    final rng = math.Random(7);
    for (var i = 0; i < _count; i++) {
      final x = rng.nextDouble() * size.width;
      final y = rng.nextDouble() * size.height;
      final radius = 0.6 + rng.nextDouble() * 1.4;
      final basePhase = rng.nextDouble() * 2 * math.pi;
      final twinkle =
          0.5 + 0.5 * (0.5 + 0.5 * math.sin(2 * math.pi * t + basePhase));
      canvas.drawCircle(
        Offset(x, y),
        radius,
        Paint()..color = _dust.withValues(alpha: 0.18 * twinkle),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StarFieldPainter old) => old.t != t;
}
