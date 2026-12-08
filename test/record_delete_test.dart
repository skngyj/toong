import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/record_store.dart';
import 'package:toong/data/room_store.dart';
import 'package:toong/domain/models.dart';
import 'package:toong/theme.dart';

void main() {
  late LocalRoomStore store;
  late Room room;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = LocalRoomStore();
    room = await store.createRoom('금요일 모임', '민수');
    final me = room.members.single.id;
    room = await store.saveRoom(
      room.copyWith(
        expenses: [
          Expense(
            id: 'e1',
            title: '분식',
            payerId: me,
            items: [
              LineItem(id: 'i1', name: '떡볶이', amount: 9000, memberIds: [me]),
            ],
          ),
        ],
      ),
    );
    room = await store.completeRoom(room);
  });

  test('지운 기록은 완료된 방이 서버에 남아 있어도 다시 저장되지 않는다', () async {
    final records = RecordStore();
    await keepCompleted(store, room);
    expect((await records.list()).single.roomId, room.id);

    await records.remove(room.id);
    await keepCompleted(store, room);
    await records.keep(room);
    expect(await records.list(), isEmpty);
  });

  testWidgets('참여중인 방 목록을 다시 열어도 지운 기록이 돌아오지 않는다', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: RoomListPage(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('금요일 모임'), findsOneWidget);

    await tester.tap(find.text('금요일 모임'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('기록 지우기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: RoomListPage(store: store),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('금요일 모임'), findsNothing);
    expect(await RecordStore().list(), isEmpty);
  });

  testWidgets('이어받기 창의 두 버튼은 높이가 같다', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        theme: toongTheme(),
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox();
          },
        ),
      ),
    );
    askClaim(ctx, '지수');
    await tester.pumpAndSettle();
    final left = tester.getSize(find.widgetWithText(OutlinedButton, '새로 참여'));
    final right = tester.getSize(find.widgetWithText(FilledButton, '이어받기'));
    expect(left, right);
  });
}
