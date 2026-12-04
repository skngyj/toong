import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';
import 'package:toong/domain/models.dart';
import 'package:toong/receipt_view.dart';

/// 서버처럼 화면이 주기적으로 다시 불러오게 하는 저장소.
class _PollingStore extends LocalRoomStore {
  @override
  bool get isCloud => true;
}

Future<void> actAs(String actor) async =>
    (await SharedPreferences.getInstance()).setString('toong_actor_id', actor);

void main() {
  testWidgets('방장이 정산을 완료하면 다른 사람 화면에도 바로 영수증이 나온다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = _PollingStore();
    await actAs('owner');
    var room = await store.createRoom('모임', '민수');
    await actAs('friend');
    room = await store.joinRoom(room.code, '지수');
    final [owner, friend] = room.members;
    await actAs('owner');
    room = await store.saveRoom(
      room.copyWith(
        expenses: [
          Expense(
            id: 'e1',
            title: '분식',
            payerId: owner.id,
            items: [
              LineItem(
                id: 'i1',
                name: '떡볶이',
                amount: 9000,
                memberIds: [owner.id, friend.id],
              ),
            ],
          ),
        ],
      ),
    );

    await actAs('friend');
    await tester.pumpWidget(
      MaterialApp(
        home: RoomPage(store: store, roomId: room.id),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PrintReceiptPage), findsNothing);

    // 방장이 다른 기기에서 완료한다.
    await actAs('owner');
    await store.completeRoom(room);
    await actAs('friend');

    await tester.pump(roomPollInterval);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PrintReceiptPage), findsOneWidget);
    expect(find.textContaining('방장이 정산을 완료했어요'), findsOneWidget);
    // 이 기기에도 정산 기록이 남는다.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().any((k) => k.contains('record')), isTrue);

    // 다음 확인 때 또 띄우지 않는다.
    await tester.pumpAndSettle();
    await tester.pump(roomPollInterval);
    await tester.pumpAndSettle();
    expect(find.byType(PrintReceiptPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
