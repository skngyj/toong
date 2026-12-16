import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';
import 'package:toong/domain/models.dart';
import 'package:toong/domain/settlement.dart';
import 'package:toong/push.dart';

import 'account_test.dart' show setup;

class FakePush implements Push {
  final sent = <String>[];
  final expenses = <String>[];
  final completed = <String>[];
  final joined = <String>[];
  @override
  Future<void> transferPaid(Room room, Transfer transfer) async =>
      sent.add('${transfer.from}->${transfer.to} ${transfer.amount}');
  @override
  Future<void> expenseAdded(Room room, String expenseId) async =>
      expenses.add(expenseId);
  @override
  Future<void> roomCompleted(Room room) async => completed.add(room.id);
  @override
  Future<void> memberJoined(Room room) async => joined.add(room.id);
}

void main() {
  testWidgets('송금 완료로 표시하면 상대방 알림을 보내고, 풀 때는 보내지 않는다', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final fake = FakePush();
    push = fake;
    addTearDown(() => push = NoPush());
    final (store, room, _, _) = await setup();
    final [minsu, jisu, _] = room.members;
    await tester.pumpWidget(
      MaterialApp(
        home: SettlementPage(store: store, room: room),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('민수 → 지수 송금 완료 표시'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(fake.sent, ['${minsu.id}->${jisu.id} 15000']);

    await tester.tap(find.byTooltip('민수 → 지수 송금 완료 풀기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(fake.sent, hasLength(1));
  });

  test('푸시 알림 id는 다른 알림 id와 겹치지 않는 범위', () {
    for (final key in ['a', 'msg-1', '0:1797155202275%abc']) {
      final id = pushNotificationId(key);
      expect(id, inInclusiveRange(2000000000, 2099999999));
    }
  });

  testWidgets('지출을 고쳐 저장할 때는 새 지출 알림을 보내지 않는다', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final fake = FakePush();
    push = fake;
    addTearDown(() => push = NoPush());
    final (store, room, _, _) = await setup();
    await tester.pumpWidget(
      MaterialApp(
        home: ExpensePage(
          store: store,
          room: room,
          original: room.expenses.single,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '고깃집 2차');
    await tester.scrollUntilVisible(
      find.text('저장하고 방으로'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('저장하고 방으로'));
    await tester.pumpAndSettle();
    expect((await store.getRoom(room.id)).expenses.single.title, '고깃집 2차');
    expect(fake.expenses, isEmpty);
  });

  testWidgets('방에 들어오면 방장에게 알릴 것을 요청한다', (tester) async {
    final fake = FakePush();
    push = fake;
    addTearDown(() => push = NoPush());
    SharedPreferences.setMockInitialValues({});
    final store = LocalRoomStore();
    final prefs = await SharedPreferences.getInstance();
    final room = await store.createRoom('모임', '민수');
    await prefs.setString('toong_actor_id', 'friend');
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox();
          },
        ),
      ),
    );
    final joined = await joinWithClaim(ctx, store, room.code, '지수');
    expect(joined!.members, hasLength(2));
    expect(fake.joined, [room.id]);
  });
}
