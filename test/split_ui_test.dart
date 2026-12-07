import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';

void main() {
  testWidgets('항목을 몇 인분씩 나누면 두 항목이 되고 금액 합은 그대로다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalRoomStore();
    final room = await store.createRoom('모임', '민수');
    await tester.pumpWidget(
      MaterialApp(
        home: ExpensePage(store: store, room: room),
      ),
    );
    await tester.enterText(
      find.widgetWithText(TextField, '메뉴 또는 이용 내역'),
      '치킨 ×7',
    );
    await tester.enterText(
      find.widgetWithText(TextField, '항목 총액 (원)'),
      '70000',
    );
    await tester.tap(find.text('나누기'));
    await tester.pumpAndSettle();
    expect(find.text('몇 인분씩 나눌까요?'), findsOneWidget);
    // 전체 수량은 이름에서 읽어 채운다.
    expect(find.widgetWithText(TextField, '7'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '따로 나눌 수량'), '4');
    await tester.pump();
    expect(find.textContaining('치킨 ×4 · 40,000원'), findsOneWidget);
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();

    expect(find.text('치킨 ×4'), findsOneWidget);
    expect(find.text('40000'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('치킨 ×3'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('30000'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });
}
