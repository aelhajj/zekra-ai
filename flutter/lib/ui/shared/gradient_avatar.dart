import 'package:flutter/material.dart';

/// Circular gradient avatar with optional initials. Picks a palette entry
/// deterministically from the seed (usually the person's name), so Omar
/// always reads warm orange and Sarah always reads pink — visual identity
/// stays consistent across screens. Falls back to initials when no photo is
/// available; pass a [photoPath] later to layer over.
class GradientAvatar extends StatelessWidget {
  final String seed;
  final double size;
  final double? fontSize;
  final FontWeight fontWeight;
  final String? overrideInitials;

  const GradientAvatar({
    super.key,
    required this.seed,
    this.size = 56,
    this.fontSize,
    this.fontWeight = FontWeight.w700,
    this.overrideInitials,
  });

  static const _palette = <_AvatarGradient>[
    _AvatarGradient(Color(0xFFFFB088), Color(0xFFFF8A65)), // warm peach
    _AvatarGradient(Color(0xFFF7A8C0), Color(0xFFEB6E91)), // rose pink
    _AvatarGradient(Color(0xFFAEC8F0), Color(0xFF7FA7E0)), // sky blue
    _AvatarGradient(Color(0xFFCFB8F2), Color(0xFFA589D9)), // soft lavender
    _AvatarGradient(Color(0xFF9AD9C2), Color(0xFF59B89A)), // mint
    _AvatarGradient(Color(0xFFFFD194), Color(0xFFF0A858)), // golden honey
    _AvatarGradient(Color(0xFFB8D4D0), Color(0xFF7FB0AC)), // sage
    _AvatarGradient(Color(0xFFE0AAD8), Color(0xFFB87FB0)), // mauve
  ];

  static int _hash(String s) {
    if (s.isEmpty) return 0;
    var h = 0;
    for (final c in s.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return h;
  }

  String get _initials {
    if (overrideInitials != null) return overrideInitials!;
    final src = seed.trim();
    if (src.isEmpty) return '·';
    final parts = src.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '·';
    if (parts.length == 1) return parts[0][0].toUpperCase();
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }

  _AvatarGradient get _gradient => _palette[_hash(seed) % _palette.length];

  @override
  Widget build(BuildContext context) {
    final g = _gradient;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [g.start, g.end],
        ),
        boxShadow: [
          BoxShadow(
            color: g.end.withValues(alpha: 0.30),
            blurRadius: size * 0.25,
            offset: Offset(0, size * 0.10),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: Text(
        _initials,
        style: TextStyle(
          color: Colors.white,
          fontSize: fontSize ?? size * 0.42,
          fontWeight: fontWeight,
          letterSpacing: 0.3,
          height: 1,
        ),
      ),
    );
  }
}

class _AvatarGradient {
  final Color start;
  final Color end;
  const _AvatarGradient(this.start, this.end);
}
