import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:native_exif/native_exif.dart';

/// EXIF metadata extracted from a photo. All fields are optional — the photo
/// may be a screenshot, a downloaded image stripped of EXIF, or a HEIC on a
/// platform without HEIC support.
class PhotoMetadata {
  /// ISO date 'YYYY-MM-DD' parsed from DateTimeOriginal.
  final String? dateTaken;

  /// WGS-84 latitude in decimal degrees, sign applied from GPSLatitudeRef.
  final double? gpsLatitude;

  /// WGS-84 longitude in decimal degrees, sign applied from GPSLongitudeRef.
  final double? gpsLongitude;

  /// EXIF orientation tag (1–8). Helpful when displaying the original file
  /// without re-encoding — the renderer can rotate accordingly.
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

/// Read EXIF from [imagePath] using the OS-native EXIF library (iOS / Android).
///
/// Best-effort: returns an empty [PhotoMetadata] when EXIF is missing,
/// unreadable, or the platform doesn't support the format. Never throws.
///
/// On desktop (macOS dev runs) `native_exif` throws on the platform channel;
/// we catch and degrade to empty rather than failing the ingest pipeline.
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

/// EXIF DateTimeOriginal is "YYYY:MM:DD HH:MM:SS". Strip to "YYYY-MM-DD".
String? _parseDateTaken(String? raw) {
  if (raw == null || raw.length < 10) return null;
  final datePart = raw.substring(0, 10);
  if (!datePart.contains(':')) return null;
  return datePart.replaceAll(':', '-');
}

/// Convert EXIF GPS rational ("deg/1,min/1,sec/100") + hemisphere ref to a
/// signed decimal degree. Returns null if either input is missing/malformed.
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
