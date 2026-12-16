import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'data/room_store.dart';
import 'domain/models.dart';
import 'push.dart';
import 'reminders.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  final cloud = url.isNotEmpty && key.isNotEmpty;
  if (cloud) {
    await Supabase.initialize(url: url, publishableKey: key);
  }
  // 정기 구독 알림으로 앱이 켜졌는지 확인하고, 알림을 누를 때를 받을 준비를 한다.
  final shared = reminders;
  if (shared is PluginReminders) await shared.start();
  if (cloud) {
    // 송금 완료 같은 방 소식을 앱이 꺼져 있어도 받는다.
    final fcm = FcmPush(Supabase.instance.client);
    push = fcm;
    // 웹 시연판은 푸시를 받지 않고 보내기만 한다(받는 쪽은 휴대폰).
    if (!kIsWeb) unawaited(fcm.start());
  }
  final app = ToongApp(
    // 앱 링크(toong://join/코드, 웹 링크 페이지가 연다)로 앱을 열었을 때의 주소를 받는다.
    // 웹 시연판은 주소의 ?c=방코드로 바로 입장 화면을 연다.
    links: kIsWeb ? webJoinLink(Uri.base) : AppLinks().uriLinkStream,
    store: cloud ? CloudRoomStore(Supabase.instance.client) : LocalRoomStore(),
  );
  // 웹 시연판은 넓은 화면에서도 휴대폰 폭으로 가운데에 보여준다.
  runApp(
    kIsWeb
        ? ColoredBox(
            color: const Color(0xFFE9EEF0),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: app,
              ),
            ),
          )
        : app,
  );
}

/// 웹 시연판 주소(`/app/?c=방코드`)에 방 코드가 있으면 앱 링크로 바꿔 한 번 보낸다.
Stream<Uri> webJoinLink(Uri page) {
  final code = page.queryParameters['c'];
  if (code == null || code.isEmpty) return const Stream.empty();
  return Stream.value(Uri.parse(appLink(code)));
}
