import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';
import 'package:toong/domain/models.dart';
import 'package:toong/domain/room_alert.dart';
import 'package:toong/reminders.dart';

import 'subscription_test.dart' show FakeReminders;

Room room0({
  required DateTime last,
  DateTime? completed,
  DateTime? frozen,
  String id = 'r1',
}) => Room(
  id: id,
  code: 'ABC2345',
  name: '금요일 모임',
  ownerMemberId: 'a',
  members: const [Member(id: 'a', name: '민수', actorId: 'x')],
  version: 1,
  lastActivityAt: last,
  completedAt: completed,
  frozenAt: frozen,
  expenses: const [],
);

class FakeRoomAlerts implements RoomAlerts {
  final log = <String>[];
  @override
  Future<void> update(Room room) async => log.add('update ${room.name}');
  @override
  Future<void> sync(List<Room> rooms) async =>
      log.add('sync ${rooms.map((r) => r.name).join(',')}');
  @override
  Future<void> cancel(String roomId) async => log.add('cancel');
}

void main() {
  test('삭제 3일 전과 하루 전에 알리고, 시각은 낮으로 옮긴다', () {
    // 마지막 입력 12월 1일 15시 → 12월 31일 15시 삭제.
    final room = room0(last: DateTime(2026, 12, 1, 15));
    final alerts = roomDeleteAlerts(room, DateTime(2026, 12, 2));
    expect(alerts.map((a) => a.at), [
      DateTime(2026, 12, 28, 15),
      DateTime(2026, 12, 30, 15),
    ]);
    expect(alerts[0].title, '「금요일 모임」 방이 3일 뒤 삭제돼요');
    expect(alerts[1].title, '「금요일 모임」 방이 1일 뒤 삭제돼요');
    expect(alerts[1].body, contains('30일 동안 입력이 없으면'));

    // 새벽 2시에 삭제되면 하루 전 알림은 전날 새벽이 아니라 9시에, 밤 23시면 21시에.
    final dawn = roomDeleteAlerts(
      room0(last: DateTime(2026, 12, 1, 2)),
      DateTime(2026, 12, 2),
    );
    expect(dawn[1].at, DateTime(2026, 12, 30, 9));
    expect(dawn[1].title, '「금요일 모임」 방이 17시간 뒤 삭제돼요');
    final night = roomDeleteAlerts(
      room0(last: DateTime(2026, 12, 1, 23)),
      DateTime(2026, 12, 2),
    );
    expect(night[1].at, DateTime(2026, 12, 30, 21));
  });

  test('지난 알림은 빼고, 완료된 방은 알리지 않고, 얼린 방은 안내가 다르다', () {
    final room = room0(last: DateTime(2026, 12, 1, 15));
    expect(roomDeleteAlerts(room, DateTime(2026, 12, 29)), hasLength(1));
    expect(roomDeleteAlerts(room, DateTime(2026, 12, 31)), isEmpty);
    expect(
      roomDeleteAlerts(
        room0(
          last: DateTime(2026, 12, 1, 15),
          completed: DateTime(2026, 12, 1, 16),
        ),
        DateTime(2026, 12, 1, 17),
      ),
      isEmpty,
    );
    final frozen = roomDeleteAlerts(
      room0(last: DateTime(2026, 12, 1, 15), frozen: DateTime(2026, 12, 1, 15)),
      DateTime(2026, 12, 2),
    );
    expect(frozen.first.body, contains('얼린 방도'));
  });

  test('알림 id는 방마다 다르고 구독 알림과 겹치지 않는다', () {
    final a0 = roomAlertId('11111111-aaaa', 0);
    final a1 = roomAlertId('11111111-aaaa', 1);
    final b0 = roomAlertId('22222222-bbbb', 0);
    expect(a1, a0 + 1);
    expect(b0, isNot(a0));
    for (final id in [a0, a1, b0]) {
      expect(id, greaterThanOrEqualTo(1000000000));
      expect(id, lessThan(0x7fffffff));
    }
    expect(roomAlertPayload('r1'), 'room:r1');
  });

  Future<void> createRoom(WidgetTester tester) async {
    await tester.tap(find.text('새 방 만들기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), '저녁 모임');
    await tester.enterText(find.byType(TextFormField).at(1), '민수');
    await tester.tap(find.text('방 만들기'));
    await tester.pumpAndSettle();
  }

  testWidgets('방을 만들면 알림을 맞추고, 시작 화면은 목록으로 맞추고, 삭제하면 지운다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fake = FakeRoomAlerts();
    final original = roomAlerts;
    final originalReminders = reminders;
    addTearDown(() {
      roomAlerts = original;
      reminders = originalReminders;
    });
    roomAlerts = fake;
    reminders = FakeReminders(); // 알림이 이미 켜져 있다.
    final store = LocalRoomStore();
    await tester.pumpWidget(ToongApp(store: store));
    await tester.pumpAndSettle();
    await createRoom(tester);
    expect(fake.log, contains('update 저녁 모임'));
    // 알림이 켜져 있으면 묻지 않는다.
    expect(find.text('방 삭제 전에 알려드릴까요?'), findsNothing);
    expect(find.textContaining('알림 켜기'), findsNothing);

    // 참여 중인 방 목록을 열면 목록으로 알림을 맞춘다.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('참여중인 방 목록'));
    await tester.pumpAndSettle();
    expect(fake.log, contains('sync 저녁 모임'));

    // 목록의 휴지통으로 방을 지우면 알림도 지운다.
    fake.log.clear();
    await tester.tap(find.byTooltip('방 삭제'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(fake.log, contains('cancel'));
    expect(await store.listRooms(), isEmpty);
  });

  testWidgets('알림이 꺼져 있으면 처음 방에서 한 번 묻고, 허용하면 켠다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final original = roomAlerts;
    final originalReminders = reminders;
    addTearDown(() {
      roomAlerts = original;
      reminders = originalReminders;
    });
    roomAlerts = FakeRoomAlerts();
    final fake = FakeReminders()..on = false;
    reminders = fake;
    await tester.pumpWidget(ToongApp(store: LocalRoomStore()));
    await tester.pumpAndSettle();
    await createRoom(tester);
    expect(find.text('방 삭제 전에 알려드릴까요?'), findsOneWidget);
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(fake.asked, 1);
    expect(find.text('알림을 켰어요. 방이 지워지기 전에 알려드릴게요.'), findsOneWidget);
    expect(find.textContaining('알림 켜기'), findsNothing);
  });

  testWidgets('거절하면 방 화면에 알림 켜기가 남고, 다시 묻지 않는다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final original = roomAlerts;
    final originalReminders = reminders;
    addTearDown(() {
      roomAlerts = original;
      reminders = originalReminders;
    });
    roomAlerts = FakeRoomAlerts();
    final fake = FakeReminders()
      ..on = false
      ..allow = false;
    reminders = fake;
    final store = LocalRoomStore();
    await tester.pumpWidget(ToongApp(store: store));
    await tester.pumpAndSettle();
    await createRoom(tester);
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(find.textContaining('설정 > 애플리케이션 > 퉁 > 알림'), findsOneWidget);
    expect(find.text('삭제 전 알림이 꺼져 있어요 · 알림 켜기'), findsOneWidget);

    // 방에 다시 들어와도 저절로 묻지는 않는다.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('참여중인 방 목록'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('저녁 모임'));
    await tester.pumpAndSettle();
    expect(find.text('방 삭제 전에 알려드릴까요?'), findsNothing);
    expect(fake.asked, 1);

    // 버튼으로 다시 켤 수 있다.
    fake.allow = true;
    await tester.tap(find.text('삭제 전 알림이 꺼져 있어요 · 알림 켜기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(fake.asked, 2);
    expect(find.textContaining('알림 켜기'), findsNothing);
  });
}
