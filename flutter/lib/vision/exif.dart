import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:native_exif/native_exif.dart';

class PhotoMetadata {
  /// ISO date 'YYYY-MM-DD' parsed from DateTimeOriginal.
  final String? dateTaken;
  final double? gpsLatitude;
  final double? gpsLongitude;
  /// EXIF orientation tag (1–8).
  final int? orientation;

  const PhotoMetadata({
    this.dateTaken,
    this.gpsLatitude,
    this.gpsLongitude,
    this.orientation,
  });

  bool get isEmpty =>
      dateTaken == null &&
      gpsLatitude == null &&
      gpsLongitude == null &&
      orientation == null;
}

/// Best-effort EXIF read. Returns an empty [PhotoMetadata] when EXIF is
/// missing, unreadable, or the platform channel fails (e.g. desktop dev runs).
/// Never throws.
Future<PhotoMetadata> extractMetadata(String imagePath) async {
  if (!File(imagePath).existsSync()) return const PhotoMetadata();

  Exif? exif;
  try {
    exif = await Exif.fromPath(imagePath);
    final attrs = await exif.getAttributes() ?? <String, Object>{};

    return PhotoMetadata(
      dateTaken: _parseDateTaken(attrs['DateTimeOriginal'] as String?),
      gpsLatitude: _parseGpsCoordinate(
        attrs['GPSLatitude'] as String?,
        attrs['GPSLatitudeRef'] as String?,
      ),
      gpsLongitude: _parseGpsCoordinate(
        attrs['GPSLongitude'] as String?,
        attrs['GPSLongitudeRef'] as String?,
      ),
      orientation: int.tryParse('${attrs['Orientation'] ?? ''}'),
    );
  } catch (e) {
    debugPrint('exif: extract failed for $imagePath: $e');
    return const PhotoMetadata();
  } finally {
    await exif?.close();
  }
}

/// EXIF DateTimeOriginal is "YYYY:MM:DD HH:MM:SS"; strip to "YYYY-MM-DD".
String? _parseDateTaken(String? raw) {
  if (raw == null || raw.length < 10) return null;
  final datePart = raw.substring(0, 10);
  if (!datePart.contains(':')) return null;
  return datePart.replaceAll(':', '-');
}

/// EXIF GPS rational ("deg/1,min/1,sec/100") + hemisphere ref → signed decimal.
double? _parseGpsCoordinate(String? rational, String? ref) {
  if (rational == null || ref == null) return null;
  final parts = rational.split(',').map((s) => s.trim()).toList();
  if (parts.length != 3) return null;

  double? toDouble(String fraction) {
    if (!fraction.contains('/')) return double.tryParse(fraction);
    final pieces = fraction.split('/');
    if (pieces.length != 2) return null;
    final num = double.tryParse(pieces[0]);
    final denom = double.tryParse(pieces[1]);
    if (num == null || denom == null || denom == 0) return null;
    return num / denom;
  }

  final degrees = toDouble(parts[0]);
  final minutes = toDouble(parts[1]);
  final seconds = toDouble(parts[2]);
  if (degrees == null || minutes == null || seconds == null) return null;

  final magnitude = degrees + (minutes / 60) + (seconds / 3600);
  final upper = ref.trim().toUpperCase();
  return (upper == 'S' || upper == 'W') ? -magnitude : magnitude;
}
