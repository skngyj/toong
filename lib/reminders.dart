import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'domain/models.dart';
import 'domain/room_alert.dart';
import 'domain/subscription.dart';

/// 앞으로 몇 달 치 결제일·받을 날 알림을 미리 예약할지. 앱을 열 때마다 다시 채운다.
const reminderMonths = 12;

/// 정기 구독 결제일 알림. 위젯 테스트에서 바꿔 끼울 수 있게 변수로 둔다.
Reminders reminders = kIsWeb ? const NoReminders() : PluginReminders();

/// 알림을 눌렀을 때 그 구독 id가 들어온다.
final reminderTaps = StreamController<String>.broadcast();

abstract class Reminders {
  /// 알림 권한을 묻는다(Android 13 이상). 허용됐으면 true.
  Future<bool> requestPermission();

  /// 이 앱의 알림이 켜져 있는지. 알 수 없으면 null.
  Future<bool?> enabled();

  /// 이 구독의 알림을 모두 지우고 다가오는 결제일로 다시 예약한다.
  Future<void> schedule(Subscription sub, {DateTime? now});

  Future<void> cancel(Subscription sub);

  /// 결제일 알림을 지금 한 번 보여준다(미리 보기).
  Future<void> showNow(Subscription sub);
}

/// 구독 하나에 미리 예약하는 알림 수의 상한. 사람마다 받는 날이 달라 한 달에 여러 번 울릴 수 있다.
const maxAlertsPerSubscription = 99;

/// 알림 id: 구독마다 [Subscription.notifyBase] × 100부터 +0~98. +99는 미리 보기.
int alertNotificationId(Subscription s, int index) =>
    s.notifyBase * 100 + index;

class PluginReminders implements Reminders {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'subscription',
      '정기 구독 결제일',
      channelDescription: '함께 쓰는 구독의 결제일과 보낼·받을 돈을 알려줘요.',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  Future<void> _init() async {
    if (_ready) return;
    _ready = true;
    tzdata.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Seoul'));
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) {
        final id = response.payload;
        if (id != null && id.isNotEmpty) reminderTaps.add(id);
      },
    );
    // 꺼져 있던 앱이 알림으로 켜졌으면 그 구독을 연다.
    final launch = await _plugin.getNotificationAppLaunchDetails();
    final id = launch?.notificationResponse?.payload;
    if (launch?.didNotificationLaunchApp == true && id != null) {
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        reminderTaps.add(id);
      });
    }
  }

  static const pushChannel = AndroidNotificationChannel(
    'toong_push',
    '방 소식',
    description: '송금 완료처럼 방에서 생긴 일을 알려줘요.',
    importance: Importance.high,
  );

  /// 푸시 알림 채널을 만든다. 앱이 꺼져 있을 때 오는 푸시도 이 채널로 뜬다.
  Future<void> createPushChannel() async {
    await _init();
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(pushChannel);
  }

  /// 앱을 쓰는 중에 온 푸시를 보여준다(이때는 시스템이 대신 띄우지 않는다).
  Future<void> showPush(
    int id,
    String title,
    String body,
    String payload,
  ) async {
    await _init();
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          pushChannel.id,
          pushChannel.name,
          channelDescription: pushChannel.description,
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      payload: payload,
    );
  }

  /// 앱이 켜질 때 부른다. 알림으로 켜졌는지 확인하고 알림을 받을 준비를 한다.
  Future<void> start() async {
    try {
      await _init();
    } catch (error) {
      debugPrint('reminders: $error');
    }
  }

  @override
  Future<bool> requestPermission() async {
    await _init();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      return await android.requestNotificationsPermission() ?? false;
    }
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    return await ios?.requestPermissions(alert: true, sound: true) ?? false;
  }

  @override
  Future<bool?> enabled() async {
    await _init();
    return _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.areNotificationsEnabled();
  }

  @override
  Future<void> schedule(Subscription sub, {DateTime? now}) async {
    await _init();
    await cancel(sub);
    final from = now ?? DateTime.now();
    final alerts = subscriptionAlerts(
      sub,
      from,
      months: reminderMonths,
    ).take(maxAlertsPerSubscription);
    for (final (i, alert) in alerts.indexed) {
      await _plugin.zonedSchedule(
        id: alertNotificationId(sub, i),
        title: alert.title,
        body: alert.body,
        scheduledDate: tz.TZDateTime.from(alert.at, tz.local),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: sub.id,
      );
    }
  }

  @override
  Future<void> cancel(Subscription sub) async {
    await _init();
    for (var i = 0; i < maxAlertsPerSubscription; i++) {
      await _plugin.cancel(id: alertNotificationId(sub, i));
    }
  }

  @override
  Future<void> showNow(Subscription sub) async {
    await _init();
    final message = billingMessage(sub);
    await _plugin.show(
      id: sub.notifyBase * 100 + 99,
      title: message.title,
      body: message.body,
      notificationDetails: _details,
      payload: sub.id,
    );
  }
}

/// 방 삭제 전 알림. 위젯 테스트에서 바꿔 끼운다.
RoomAlerts roomAlerts = kIsWeb ? const NoRoomAlerts() : PluginRoomAlerts();

abstract class RoomAlerts {
  /// 이 방의 삭제 전 알림을 다시 맞춘다. 완료된 방이면 지운다.
  Future<void> update(Room room);

  /// 방 목록 전체로 맞춘다. 목록에 없는 방(나간 방, 지워진 방)의 알림은 지운다.
  Future<void> sync(List<Room> rooms);

  Future<void> cancel(String roomId);
}

/// 실제 기기 알림. 실패해도 앱 흐름을 막지 않는다.
class PluginRoomAlerts implements RoomAlerts {
  PluginRoomAlerts({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final DateTime Function() _clock;
  final _plugin = FlutterLocalNotificationsPlugin();

  /// 방마다 마지막으로 예약한 삭제 시각. 같으면 다시 예약하지 않는다.
  final _scheduled = <String, DateTime?>{};

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'room_delete',
      '방 삭제 알림',
      channelDescription: '입력이 없어 방이 지워지기 전에 알려줘요.',
      importance: Importance.high,
      priority: Priority.high,
    ),
  );

  Future<void> _guard(Future<void> Function() work) async {
    try {
      // 알림 플러그인 준비(알림 눌렀을 때 처리 포함)는 구독 알림과 함께 쓴다.
      final shared = reminders;
      if (shared is! PluginReminders) return;
      await shared._init();
      await work();
    } catch (error) {
      debugPrint('room alerts: $error');
    }
  }

  Future<void> _cancelIds(String roomId) async {
    for (var i = 0; i < roomAlertLeads.length; i++) {
      await _plugin.cancel(id: roomAlertId(roomId, i));
    }
  }

  Future<void> _schedule(Room room) async {
    final key = room.isCompleted ? null : room.expiresAt;
    if (_scheduled.containsKey(room.id) && _scheduled[room.id] == key) return;
    _scheduled[room.id] = key;
    await _cancelIds(room.id);
    for (final alert in roomDeleteAlerts(room, _clock())) {
      await _plugin.zonedSchedule(
        id: roomAlertId(room.id, alert.index),
        title: alert.title,
        body: alert.body,
        scheduledDate: tz.TZDateTime.from(alert.at, tz.local),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: roomAlertPayload(room.id),
      );
    }
  }

  @override
  Future<void> update(Room room) => _guard(() => _schedule(room));

  @override
  Future<void> sync(List<Room> rooms) => _guard(() async {
    final keep = {for (final r in rooms) roomAlertPayload(r.id)};
    for (final pending in await _plugin.pendingNotificationRequests()) {
      final payload = pending.payload ?? '';
      if (payload.startsWith('room:') && !keep.contains(payload)) {
        await _plugin.cancel(id: pending.id);
        _scheduled.remove(payload.substring(5));
      }
    }
    for (final room in rooms) {
      await _schedule(room);
    }
  });

  @override
  Future<void> cancel(String roomId) => _guard(() async {
    _scheduled.remove(roomId);
    await _cancelIds(roomId);
  });
}

/// 기기 알림이 없는 곳(웹 시연판). 알림이 켜진 것처럼 답해 권한을 묻지 않는다.
class NoReminders implements Reminders {
  const NoReminders();
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<bool?> enabled() async => true;
  @override
  Future<void> schedule(Subscription sub, {DateTime? now}) async {}
  @override
  Future<void> cancel(Subscription sub) async {}
  @override
  Future<void> showNow(Subscription sub) async {}
}

/// 방 삭제 전 알림을 예약하지 않는다(웹 시연판).
class NoRoomAlerts implements RoomAlerts {
  const NoRoomAlerts();
  @override
  Future<void> update(Room room) async {}
  @override
  Future<void> sync(List<Room> rooms) async {}
  @override
  Future<void> cancel(String roomId) async {}
}
