import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../models/entities.dart';

/// Abstraction the materializer depends on so tests can inject a fake.
abstract class NotificationScheduler {
  Future<void> scheduleReminder(ReminderEntity reminder);
  Future<void> cancelReminder(String uid);
  Future<void> cancelAll();
}

/// Notification id derived from [uid]. FNV-1a 32-bit hash, deterministic
/// across runs so cancelReminder(uid) lines up with scheduleReminder(uid)
/// without persisting an extra mapping. Sign bit cleared so it fits a
/// positive Dart int. Replaces a prior hex-prefix scheme that crashed on
/// non-UUID uids like the materializer's `med_${uuid}:${iso}` format.
int notificationIdForUid(String uid) {
  var hash = 0x811c9dc5;
  for (final byte in uid.codeUnits) {
    hash = (hash ^ byte) & 0xffffffff;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}

const String _channelId = 'zekra_reminders';
const String _channelName = 'Zekra reminders';
const String _channelDescription = 'Medication and event reminders';

class NotificationService implements NotificationScheduler {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  /// Set by [initialize] so the tap handler can push a route from anywhere.
  GlobalKey<NavigatorState>? _navigatorKey;

  /// Resolved by [initialize] from runtime probes; falls back to inexact
  /// scheduling when the OS denies SCHEDULE_EXACT_ALARM. Assigned exactly
  /// once during [initialize].
  late final AndroidScheduleMode _scheduleMode;

  /// Optional override the materializer can pass when building a route.
  /// Set when DoseDueScreen is wired in main.dart.
  void Function(BuildContext context, String reminderUid)? onTap;

  Future<void> initialize(GlobalKey<NavigatorState> navigatorKey) async {
    _navigatorKey = navigatorKey;

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const macosInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const iosInit = DarwinInitializationSettings();
    const initSettings = InitializationSettings(
      android: androidInit,
      macOS: macosInit,
      iOS: iosInit,
    );

    await _plugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: _handleResponse,
    );

    final androidImpl = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (androidImpl == null) {
      _scheduleMode = AndroidScheduleMode.exactAllowWhileIdle;
      return;
    }

    await androidImpl.createNotificationChannel(
      const AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDescription,
        importance: Importance.high,
      ),
    );
    await androidImpl.requestNotificationsPermission();
    final canExact =
        await androidImpl.canScheduleExactNotifications() ?? false;
    _scheduleMode = canExact
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
  }

  /// Inspect a tap that launched the app cold. Call from main() after
  /// [initialize] to surface the dose screen on first frame.
  Future<String?> consumeLaunchPayload() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return details.notificationResponse?.payload;
  }

  @override
  Future<void> scheduleReminder(ReminderEntity reminder) async {
    final triggerAt = reminder.triggerAt;
    if (triggerAt == null) return;
    final dt = DateTime.tryParse(triggerAt);
    if (dt == null) return;
    final scheduled = tz.TZDateTime.from(dt, tz.local);
    if (scheduled.isBefore(tz.TZDateTime.now(tz.local))) return;

    await _plugin.zonedSchedule(
      id: notificationIdForUid(reminder.uid),
      title: reminder.title,
      body: reminder.content,
      scheduledDate: scheduled,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      androidScheduleMode: _scheduleMode,
      payload: reminder.uid,
    );
  }

  @override
  Future<void> cancelReminder(String uid) =>
      _plugin.cancel(id: notificationIdForUid(uid));

  @override
  Future<void> cancelAll() => _plugin.cancelAll();

  void _handleResponse(NotificationResponse response) {
    final uid = response.payload;
    if (uid == null || uid.isEmpty) return;
    final ctx = _navigatorKey?.currentContext;
    if (ctx == null) return;
    onTap?.call(ctx, uid);
  }
}
