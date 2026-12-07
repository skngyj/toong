import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';

void main() {
  testWidgets('새 지출의 결제자는 입력하는 사람으로 시작한다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalRoomStore();
    final prefs = await SharedPreferences.getInstance();
    var room = await store.createRoom('모임', '민수');
    final owner = prefs.getString('toong_actor_id')!;
    await prefs.setString('toong_actor_id', 'friend');
    room = await store.joinRoom(room.code, '지수');
    await prefs.setString('toong_actor_id', owner);
    room = await store.setMemberExpenses(room, true);
    await prefs.setString('toong_actor_id', 'friend');

    await tester.pumpWidget(
      MaterialApp(
        home: RoomPage(store: store, roomId: room.id),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('지출 추가'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('지출 추가'));
    await tester.pumpAndSettle();
    final payer = tester.widget<DropdownButtonFormField<String>>(
      find.byType(DropdownButtonFormField<String>).first,
    );
    expect(payer.initialValue, room.members.last.id);
    expect(find.text('지수'), findsWidgets);
  });
}
