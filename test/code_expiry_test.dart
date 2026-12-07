import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';
import 'package:toong/domain/models.dart';
import 'package:toong/receipt_view.dart';

Matcher throwsMessage(String message) =>
    throwsA(isA<StateError>().having((e) => e.message, 'message', message));

void main() {
  late DateTime now;
  late LocalRoomStore store;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2026, 12, 2, 12);
    store = LocalRoomStore(clock: () => now);
  });

  Future<T> asFriend<T>(String actor, Future<T> Function() run) async {
    final owner = prefs.getString('toong_actor_id')!;
    await prefs.setString('toong_actor_id', actor);
    try {
      return await run();
    } finally {
      await prefs.setString('toong_actor_id', owner);
    }
  }

  test('남은 시간 글', () {
    expect(
      codeRemainingLabel(const Duration(minutes: 48, seconds: 30)),
      '48분 남음',
    );
    expect(codeRemainingLabel(const Duration(seconds: 20)), '곧 만료');
    expect(codeRemainingLabel(Duration.zero), '만료됨');
  });

  test('방 코드는 1시간 동안만 새 참여자가 쓰고, 이미 들어온 사람은 계속 연다', () async {
    final room = await store.createRoom('모임', '민수');
    expect(room.codeExpiresAt, now.add(roomCodeLimit));
    expect(room.codeLeftAt(now), const Duration(hours: 1));

    now = now.add(const Duration(minutes: 59));
    await asFriend('a2', () => store.joinRoom(room.code, '지수'));

    now = now.add(const Duration(minutes: 2));
    await expectLater(
      asFriend('a3', () => store.joinRoom(room.code, '현우')),
      throwsMessage(roomCodeExpiredMessage),
    );
    // 이미 들어온 지수는 만료와 상관없이 다시 열 수 있다.
    final reopened = await asFriend(
      'a2',
      () => store.joinRoom(room.code, '지수'),
    );
    expect(reopened.members, hasLength(2));
    // JSON으로 저장했다 읽어도 만료 시각이 남는다.
    expect(Room.decode(reopened.encode()).codeExpiresAt, room.codeExpiresAt);
  });

  test('방장만 새 코드를 만들고, 이전 코드는 바로 막힌다', () async {
    var room = await store.createRoom('모임', '민수');
    final oldCode = room.code;
    await asFriend('a2', () => store.joinRoom(room.code, '지수'));
    now = now.add(const Duration(hours: 3));
    await expectLater(
      asFriend('a2', () => store.renewCode(room)),
      throwsMessage('방장만 새 방 코드를 만들 수 있어요.'),
    );

    room = await store.renewCode(room);
    expect(room.code, isNot(oldCode));
    expect(room.codeExpiresAt, now.add(roomCodeLimit));
    await expectLater(
      asFriend('a3', () => store.joinRoom(oldCode, '현우')),
      throwsMessage('방 코드를 찾을 수 없습니다.'),
    );
    final joined = await asFriend('a3', () => store.joinRoom(room.code, '현우'));
    expect(joined.members.map((m) => m.name), ['민수', '지수', '현우']);

    // 지출 저장은 코드와 만료 시각을 바꾸지 않는다.
    final saved = await store.saveRoom(
      (await store.getRoom(room.id))
          .copyWith(codeExpiresAt: DateTime.utc(2099)),
    );
    expect(saved.codeExpiresAt, room.codeExpiresAt);

    // 얼린 방은 새 코드를 만들 수 없고, 들어오려 하면 얼린 방 안내가 먼저 나온다.
    final frozen = await store.freezeRoom(saved);
    await expectLater(
      store.renewCode(frozen),
      throwsMessage(roomFrozenMessage),
    );
    await expectLater(
      asFriend('a4', () => store.joinRoom(room.code, '수아')),
      throwsMessage(roomFrozenMessage),
    );
  });

  testWidgets('방 화면에 남은 시간을 보여주고, 만료되면 방장이 새 코드를 만든다', (tester) async {
    // 방은 2시간 전에 만들어 코드가 이미 만료돼 있다.
    var clock = DateTime.now().subtract(const Duration(hours: 2));
    final local = LocalRoomStore(clock: () => clock);
    final room = await local.createRoom('금요일 모임', '민수');
    clock = DateTime.now();
    await tester.pumpWidget(
      MaterialApp(
        home: RoomPage(store: local, roomId: room.id),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('만료됨'), findsOneWidget);
    expect(
      find.textContaining('코드가 만료됐어요. 친구를 더 부르려면 새 코드를 만들어주세요.'),
      findsOneWidget,
    );
    expect(find.byTooltip('입장 QR 보기'), findsNothing);
    expect(find.text('공유'), findsNothing);

    await tester.tap(find.text('새 코드 만들기'));
    await tester.pumpAndSettle();
    final renewed = await local.getRoom(room.id);
    expect(renewed.code, isNot(room.code));
    expect(find.text(renewed.code), findsOneWidget);
    expect(find.textContaining('분 남음'), findsOneWidget);
    expect(find.byTooltip('입장 QR 보기'), findsOneWidget);
    expect(find.text('공유'), findsOneWidget);

    // 공유를 누르면 방 이름·코드·링크가 든 초대 글을 보낸다.
    final shared = <String>[];
    final original = shareText;
    addTearDown(() => shareText = original);
    shareText = (text, {subject}) async => shared.add(text);
    await tester.tap(find.text('공유'));
    await tester.pumpAndSettle();
    expect(shared.single, contains('「금요일 모임」'));
    expect(shared.single, contains('방 코드: ${renewed.code}'));
    expect(shared.single, contains(roomLink(renewed.code)));

    // 아직 쓸 수 있는 코드를 바꾸려 하면 한 번 묻는다.
    await tester.tap(find.text('새 코드 만들기'));
    await tester.pumpAndSettle();
    expect(find.text('새 방 코드를 만들까요?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '취소'));
    await tester.pumpAndSettle();
    expect((await local.getRoom(room.id)).code, renewed.code);
  });

  testWidgets('방장이 아니면 새 코드 버튼 없이 요청 안내만 보인다', (tester) async {
    var clock = DateTime.now().subtract(const Duration(minutes: 30));
    SharedPreferences.setMockInitialValues({});
    final local = LocalRoomStore(clock: () => clock);
    final room = await local.createRoom('금요일 모임', '민수');
    final p = await SharedPreferences.getInstance();
    await p.setString('toong_actor_id', 'friend');
    await local.joinRoom(room.code, '지수');
    clock = DateTime.now().add(const Duration(hours: 1));
    await tester.pumpWidget(
      MaterialApp(
        home: RoomPage(store: local, roomId: room.id),
      ),
    );
    await tester.pumpAndSettle();
    // 화면 시각은 지금이라 아직 30분 남았다.
    expect(find.textContaining('분 남음'), findsOneWidget);
    expect(find.text('새 코드 만들기'), findsNothing);
  });
}
