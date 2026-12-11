import 'dart:async';
import 'dart:convert';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

class LocalNotificationService {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static final _tapController =
      StreamController<Map<String, dynamic>>.broadcast();

  static Stream<Map<String, dynamic>> get tapStream => _tapController.stream;

  static const _channelId = 'dodo_push_channel';
  static const _channelName = 'DODO Notifications';
  static const _alarmChannelId = 'dodo_timer_alarm';
  static const _alarmChannelName = 'Service Timer Alarm';

  static Future<void> initialize() async {
    tz.initializeTimeZones();

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const settings = InitializationSettings(android: androidInit, iOS: iosInit);

    await _plugin.initialize(
      settings,
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload == null || payload.isEmpty) return;
        try {
          final data = Map<String, dynamic>.from(json.decode(payload) as Map);
          _tapController.add(data);
        } catch (_) {}
      },
    );

    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        _channelId,
        _channelName,
        importance: Importance.high,
        playSound: true,
      ),
    );

    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        _alarmChannelId,
        _alarmChannelName,
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
      ),
    );
  }

  static Future<void> show(RemoteMessage message) async {
    final notification = message.notification;
    if (notification == null) return;

    const androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      importance: Importance.high,
      priority: Priority.high,
      playSound: true,
    );
    const iosDetails = DarwinNotificationDetails(presentSound: true);
    const details = NotificationDetails(android: androidDetails, iOS: iosDetails);

    await _plugin.show(
      message.hashCode,
      notification.title,
      notification.body,
      details,
      payload: json.encode(message.data),
    );
  }

  // Schedules a local alarm notification to fire at [endTime].
  // Uses inexact scheduling so no SCHEDULE_EXACT_ALARM permission is needed.
  static Future<void> scheduleTimerAlarm({
    required String bookingId,
    required DateTime endTime,
    required String bookingNumber,
  }) async {
    final id = _alarmId(bookingId);
    const androidDetails = AndroidNotificationDetails(
      _alarmChannelId,
      _alarmChannelName,
      importance: Importance.max,
      priority: Priority.max,
      playSound: true,
      enableVibration: true,
      fullScreenIntent: true,
    );
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
      presentBadge: false,
    );
    const details = NotificationDetails(android: androidDetails, iOS: iosDetails);

    final scheduled = tz.TZDateTime.from(endTime.toUtc(), tz.UTC);

    await _plugin.zonedSchedule(
      id,
      'Service Timer Complete',
      'Timer for booking #$bookingNumber has ended. Tap to end service.',
      scheduled,
      details,
      androidScheduleMode: AndroidScheduleMode.inexact,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  }

  // Cancels a previously scheduled alarm notification.
  static Future<void> cancelTimerAlarm(String bookingId) async {
    await _plugin.cancel(_alarmId(bookingId));
  }

  // Shows an immediate alarm notification (used when timer expires with app in foreground).
  static Future<void> showAlarmNotification({
    required String bookingId,
    required String bookingNumber,
  }) async {
    const androidDetails = AndroidNotificationDetails(
      _alarmChannelId,
      _alarmChannelName,
      importance: Importance.max,
      priority: Priority.max,
      playSound: true,
      enableVibration: true,
    );
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
      presentBadge: false,
    );
    const details = NotificationDetails(android: androidDetails, iOS: iosDetails);

    await _plugin.show(
      _alarmId(bookingId),
      'Service Timer Complete',
      'Timer for booking #$bookingNumber has ended. Tap to end service.',
      details,
      payload: json.encode({'entity_type': 'booking', 'entity_id': bookingId}),
    );
  }

  static int _alarmId(String bookingId) =>
      bookingId.hashCode.abs() % 900000 + 100000;
}
