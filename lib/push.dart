import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'domain/models.dart';
import 'domain/settlement.dart';
import 'reminders.dart';

/// Firebase 프로젝트 `toong-4e3d9`의 Android 앱(kr.toong.app) 설정. google-services.json의 값으로,
/// 앱이 어느 Firebase 프로젝트에서 푸시를 받는지 알려 줄 뿐 비밀 값이 아니다.
const toongFirebase = FirebaseOptions(
  apiKey: 'AIzaSyDGxlzS-vY75IL6IwVdA8fJxci-wej3LBk',
  appId: '1:279832705654:android:d28374e6aeeae147107d57',
  messagingSenderId: '279832705654',
  projectId: 'toong-4e3d9',
  storageBucket: 'toong-4e3d9.firebasestorage.app',
);

/// 앱이 꺼져 있어도 오는 푸시 알림(FCM). 위젯 테스트에서 바꿔 끼울 수 있게 변수로 둔다.
Push push = NoPush();

abstract class Push {
  /// 송금 완료를 표시한 뒤 부른다. 그 송금의 상대방에게 알림이 간다.
  Future<void> transferPaid(Room room, Transfer transfer);

  /// 새 지출을 넣은 뒤 부른다. 다른 참여자 모두에게 알림이 간다(고칠 때는 부르지 않는다).
  Future<void> expenseAdded(Room room, String expenseId);

  /// 방장이 정산을 완료한 뒤 부른다. 다른 참여자 모두에게 알림이 간다.
  Future<void> roomCompleted(Room room);

  /// 방에 들어온 뒤 부른다. 방장에게 알림이 간다.
  Future<void> memberJoined(Room room);
}

/// 푸시를 쓰지 않는 앱(로컬 저장, 테스트).
class NoPush implements Push {
  @override
  Future<void> transferPaid(Room room, Transfer transfer) async {}
  @override
  Future<void> expenseAdded(Room room, String expenseId) async {}
  @override
  Future<void> roomCompleted(Room room) async {}
  @override
  Future<void> memberJoined(Room room) async {}
}

class FcmPush implements Push {
  FcmPush(this.client);
  final SupabaseClient client;
  String? _token;

  /// 앱이 켜질 때 부른다. 이 기기의 푸시 주소(토큰)를 서버에 등록하고, 알림을 누르면 그 방을 연다.
  Future<void> start() async {
    try {
      await Firebase.initializeApp(options: toongFirebase);
      final shared = reminders;
      if (shared is PluginReminders) await shared.createPushChannel();
      final messaging = FirebaseMessaging.instance;

      // 앱을 쓰는 중에 온 푸시는 시스템이 띄우지 않아 직접 띄운다.
      FirebaseMessaging.onMessage.listen(_showForeground);
      FirebaseMessaging.onMessageOpenedApp.listen(_open);
      final initial = await messaging.getInitialMessage();
      if (initial != null) {
        Future<void>.delayed(
          const Duration(milliseconds: 600),
          () => _open(initial),
        );
      }

      // 서버는 FCM HTTP v1의 등록 토큰으로 보낸다. 새 register()/onRegistered는 설치 ID(FID)를 줘서
      // 그 방식과 맞지 않아, 아직 동작하는 getToken()/onTokenRefresh를 쓴다.
      // ignore: deprecated_member_use
      _token = await messaging.getToken();
      // ignore: deprecated_member_use
      messaging.onTokenRefresh.listen((token) {
        _token = token;
        unawaited(_register());
      });
      // 익명 로그인은 방을 처음 만들거나 들어갈 때 생긴다. 그때와 앱을 켤 때 등록한다.
      client.auth.onAuthStateChange.listen((state) {
        if (state.session != null) unawaited(_register());
      });
      await _register();
    } catch (error) {
      debugPrint('push: $error');
    }
  }

  Future<void> _register() async {
    final token = _token;
    if (token == null || client.auth.currentSession == null) return;
    try {
      await client.rpc('register_toong_push_token', params: {'p_token': token});
    } catch (error) {
      debugPrint('push register: $error');
    }
  }

  void _open(RemoteMessage message) {
    final roomId = message.data['room_id'];
    if (roomId is String && roomId.isNotEmpty) reminderTaps.add('room:$roomId');
  }

  Future<void> _showForeground(RemoteMessage message) async {
    final note = message.notification;
    final roomId = message.data['room_id'];
    final shared = reminders;
    if (note == null || shared is! PluginReminders) return;
    await shared.showPush(
      pushNotificationId(message.messageId ?? '${DateTime.now()}'),
      note.title ?? '퉁',
      note.body ?? '',
      roomId is String && roomId.isNotEmpty ? 'room:$roomId' : '',
    );
  }

  /// 서버가 방에 실제로 그 일이 있는지 확인한 뒤 보낸다. 같은 일은 한 번만 간다. 실패해도 조용히 넘어간다.
  Future<void> _notify(
    Room room,
    String kind, [
    Map<String, String>? extra,
  ]) async {
    try {
      await client.functions.invoke(
        'push-notify',
        body: {'kind': kind, 'room_id': room.id, ...?extra},
      );
    } catch (error) {
      debugPrint('push notify: $error');
    }
  }

  @override
  Future<void> transferPaid(Room room, Transfer transfer) => _notify(
    room,
    'transfer_paid',
    {'from': transfer.from, 'to': transfer.to},
  );

  @override
  Future<void> expenseAdded(Room room, String expenseId) =>
      _notify(room, 'expense_added', {'expense_id': expenseId});

  @override
  Future<void> roomCompleted(Room room) => _notify(room, 'room_completed');

  @override
  Future<void> memberJoined(Room room) => _notify(room, 'member_joined');
}

/// 푸시 알림 id. 구독(100 단위)·방 삭제 알림(10억부터) id와 겹치지 않게 20억 근처를 쓴다.
int pushNotificationId(String key) {
  var hash = 0x811c9dc5;
  for (final unit in key.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return 2000000000 + hash % 100000000;
}
