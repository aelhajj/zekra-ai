// Read-only sync. Setup: google-services.json on Android,
// REVERSED_IOS_CLIENT_ID in Info.plist on iOS, Calendar API enabled in
// console.cloud.google.com.
import 'dart:convert';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import '../models/entities.dart';

class GoogleCalendarException implements Exception {
  final String message;
  const GoogleCalendarException(this.message);
  @override
  String toString() => 'GoogleCalendarException: $message';
}

const _httpTimeout = Duration(seconds: 10);

final _appointmentTitlePattern = RegExp(
  r'\b(doctor|dr\.?|clinic|hospital|appointment|physio|dentist|therapy)\b',
);
final _visitTitlePattern = RegExp(
  r'\b(visit|coming over|stopping by|come over)\b',
);
final _socialTitlePattern = RegExp(
  r'\b(party|birthday|celebration|dinner|lunch|brunch|gathering|wedding)\b',
);

class GoogleCalendarService {
  static final _googleSignIn = GoogleSignIn(
    scopes: ['https://www.googleapis.com/auth/calendar.readonly'],
  );

  Future<List<EventEntity>> fetchUpcoming({int days = 90}) async {
    GoogleSignInAccount? account = _googleSignIn.currentUser;
    account ??= await _googleSignIn.signInSilently();
    account ??= await _googleSignIn.signIn();
    if (account == null) return [];

    final headers = await account.authHeaders;
    final now = DateTime.now().toUtc();
    final end = now.add(Duration(days: days));

    final uri = Uri.https(
      'www.googleapis.com',
      '/calendar/v3/calendars/primary/events',
      {
        'timeMin': now.toIso8601String(),
        'timeMax': end.toIso8601String(),
        'singleEvents': 'true',
        'orderBy': 'startTime',
        'maxResults': '250',
      },
    );

    final response = await http.get(uri, headers: headers).timeout(
          _httpTimeout,
          onTimeout: () =>
              throw const GoogleCalendarException('Calendar API timed out'),
        );
    if (response.statusCode == 401) {
      await _googleSignIn.signOut();
      final fresh = await _googleSignIn.signIn();
      if (fresh == null) return [];
      final freshHeaders = await fresh.authHeaders;
      final retry = await http.get(uri, headers: freshHeaders).timeout(
            _httpTimeout,
            onTimeout: () => throw const GoogleCalendarException(
                'Calendar API timed out on retry'),
          );
      if (retry.statusCode != 200) {
        throw GoogleCalendarException(
            'Calendar API ${retry.statusCode}: ${retry.body}');
      }
      return _parseItems(retry.body);
    }
    if (response.statusCode != 200) {
      throw GoogleCalendarException(
          'Calendar API ${response.statusCode}: ${response.body}');
    }
    return _parseItems(response.body);
  }

  Future<void> signOut() => _googleSignIn.signOut();

  static List<EventEntity> _parseItems(String body) {
    final data = jsonDecode(body) as Map<String, dynamic>;
    final items = (data['items'] as List? ?? []).cast<Map<String, dynamic>>();
    final now = DateTime.now().toIso8601String();

    return items.map((item) {
      final googleId = item['id'] as String;
      final title = (item['summary'] as String?) ?? '(No title)';
      final description = item['description'] as String?;
      final locationRaw = (item['location'] as String?)?.trim();
      final location =
          locationRaw == null || locationRaw.isEmpty ? null : locationRaw;

      // Timed events have dateTime; all-day events only have date.
      final startObj = (item['start'] as Map<String, dynamic>?) ?? {};
      final eventDate = (startObj['dateTime'] as String?) ??
          '${startObj['date'] as String? ?? now}T00:00:00.000Z';

      return EventEntity(
        uid: 'goog_$googleId',
        title: title,
        description: description,
        location: location,
        eventDate: eventDate,
        eventType: _inferType(title),
        createdAt: now,
        updatedAt: now,
      );
    }).toList();
  }

  static String _inferType(String title) {
    final lower = title.toLowerCase();
    if (_appointmentTitlePattern.hasMatch(lower)) return 'appointment';
    if (_visitTitlePattern.hasMatch(lower)) return 'visit';
    if (_socialTitlePattern.hasMatch(lower)) return 'social';
    return 'other';
  }
}
