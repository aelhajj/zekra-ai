import 'dart:io';
import 'dart:typed_data';

/// Extract EXIF metadata from an image file.
///
/// Currently only `date_taken` is extracted (DateTimeOriginal tag).
/// Returns an empty map if EXIF is missing or unreadable.
Map<String, dynamic> extractMetadata(String imagePath) {
  try {
    final bytes = File(imagePath).readAsBytesSync();
    final dateTaken = _extractDateTimeOriginal(bytes);
    if (dateTaken != null) return {'date_taken': dateTaken};
  } catch (_) {
    // Best-effort — no EXIF is not an error.
  }
  return {};
}

/// Parse DateTimeOriginal from JPEG EXIF without pulling in a heavy package.
///
/// Scans for the Exif APP1 marker and reads the DateTimeOriginal tag (0x9003).
/// Returns an ISO date string (YYYY-MM-DD) or null.
String? _extractDateTimeOriginal(Uint8List bytes) {
  // JPEG starts with FF D8, APP1 marker is FF E1
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;

  var offset = 2;
  while (offset < bytes.length - 4) {
    if (bytes[offset] != 0xFF) return null;

    final marker = bytes[offset + 1];
    final segmentLength = (bytes[offset + 2] << 8) | bytes[offset + 3];

    // APP1 = 0xE1 (Exif data)
    if (marker == 0xE1) {
      final exifStart = offset + 4;
      // Check "Exif\0\0" header
      if (exifStart + 6 > bytes.length) return null;
      if (bytes[exifStart] != 0x45 || // 'E'
          bytes[exifStart + 1] != 0x78 || // 'x'
          bytes[exifStart + 2] != 0x69 || // 'i'
          bytes[exifStart + 3] != 0x66) { // 'f'
        return null;
      }

      // Search for DateTimeOriginal tag value pattern: "YYYY:MM:DD HH:MM:SS"
      final exifBytes = bytes.sublist(exifStart, (offset + 2 + segmentLength).clamp(0, bytes.length));
      return _findDateTimeInExif(exifBytes);
    }

    offset += 2 + segmentLength;
  }
  return null;
}

/// Scan raw EXIF bytes for a datetime string matching "YYYY:MM:DD HH:MM:SS".
String? _findDateTimeInExif(Uint8List exifBytes) {
  // Brute-force scan for the pattern — simpler than parsing full TIFF IFD structure.
  // DateTimeOriginal is always 19 ASCII chars: "2024:01:15 14:30:00"
  for (var i = 0; i < exifBytes.length - 19; i++) {
    if (exifBytes[i] == 0x32 && // '2' (year starts with 2)
        exifBytes[i + 4] == 0x3A && // ':'
        exifBytes[i + 7] == 0x3A && // ':'
        exifBytes[i + 10] == 0x20 && // ' '
        exifBytes[i + 13] == 0x3A && // ':'
        exifBytes[i + 16] == 0x3A) { // ':'
      final raw = String.fromCharCodes(exifBytes.sublist(i, i + 19));
      // Parse "YYYY:MM:DD HH:MM:SS" → "YYYY-MM-DD"
      try {
        final parts = raw.split(' ');
        if (parts.length == 2) {
          return parts[0].replaceAll(':', '-');
        }
      } catch (_) {
        continue;
      }
    }
  }
  return null;
}
