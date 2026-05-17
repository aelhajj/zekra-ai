import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../models/entities.dart';

abstract class NotificationScheduler {
  Future<void> scheduleReminder(ReminderEntity reminder);
  Future<void> cancelReminder(String uid);
  Future<void> cancelAll();
}

/// Materializer treats [ReminderOsScheduleFailed] as a loop-stop signal so
/// the rest of the horizon doesn't silently fail to schedule.
sealed class ReminderScheduleException implements Exception {
  String get message;
}

class ReminderInvalidTrigger extends ReminderScheduleException {
  @override
  final String message;
  ReminderInvalidTrigger(this.message);
  @override
  String toString() => 'ReminderInvalidTrigger: $message';
}

class ReminderTriggerInPast extends ReminderScheduleException {
  @override
  final String message;
  ReminderTriggerInPast(this.message);
  @override
  String toString() => 'ReminderTriggerInPast: $message';
}

class ReminderOsScheduleFailed extends ReminderScheduleException {
  @override
  final String message;
  final Object underlying;
  ReminderOsScheduleFailed(this.message, this.underlying);
  @override
  String toString() => 'ReminderOsScheduleFailed: $message ($underlying)';
}

/// FNV-1a 32-bit, deterministic across runs so cancelReminder(uid) lines up
/// with scheduleReminder(uid) without persisting an extra mapping. Sign bit
/// cleared for a positive Dart int.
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

  GlobalKey<NavigatorState>? _navigatorKey;

  /// Falls back to inexact scheduling when the OS denies SCHEDULE_EXACT_ALARM
  /// — required because Android 12+ revokes the permission on idle apps.
  /// Default keeps re-init safe (no LateInitializationError on retry).
  AndroidScheduleMode _scheduleMode = AndroidScheduleMode.exactAllowWhileIdle;

  String? _pendingPayload;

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

    // After the await above, drain any payload that arrived while the
    // navigator wasn't ready.
    _drainPendingPayload();

    final androidImpl = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (androidImpl == null) return;

    // Android 8+ requires a registered channel before any notification fires.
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

  Future<String?> consumeLaunchPayload() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return details.notificationResponse?.payload;
  }

  @override
  Future<void> scheduleReminder(ReminderEntity reminder) async {
    final triggerAt = reminder.triggerAt;
    if (triggerAt == null) {
      throw ReminderInvalidTrigger(
        'Reminder "${reminder.title}" has no time set.',
      );
    }
    final dt = DateTime.tryParse(triggerAt);
    if (dt == null) {
      throw ReminderInvalidTrigger(
        'Reminder "${reminder.title}" has an unparseable time: $triggerAt',
      );
    }
    final scheduled = tz.TZDateTime.from(dt, tz.local);
    if (scheduled.isBefore(tz.TZDateTime.now(tz.local))) {
      throw ReminderTriggerInPast(
        'Reminder "${reminder.title}" is set for a time in the past.',
      );
    }

    try {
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
    } catch (e) {
      throw ReminderOsScheduleFailed(
        'The OS refused to schedule "${reminder.title}".',
        e,
      );
    }
  }

  @override
  Future<void> cancelReminder(String uid) async {
    try {
      await _plugin.cancel(id: notificationIdForUid(uid));
    } catch (e) {
      debugPrint('NotificationService: cancelReminder($uid) failed: $e');
    }
  }

  @override
  Future<void> cancelAll() => _plugin.cancelAll();

  void _handleResponse(NotificationResponse response) {
    final uid = response.payload;
    if (uid == null || uid.isEmpty) return;
    _tryDeliver(uid);
  }

  void _tryDeliver(String uid) {
    final ctx = _navigatorKey?.currentContext;
    if (ctx == null) {
      // Navigator not mounted yet (cold launch via notification). Hold the
      // most recent payload — `initialize()` will drain after binding.
      _pendingPayload = uid;
      return;
    }
    onTap?.call(ctx, uid);
  }

  void _drainPendingPayload() {
    final pending = _pendingPayload;
    if (pending == null) return;
    final ctx = _navigatorKey?.currentContext;
    if (ctx == null) return;
    _pendingPayload = null;
    onTap?.call(ctx, pending);
  }
}
