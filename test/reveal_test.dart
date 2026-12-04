import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';

EditableText _field(WidgetTester tester, String label) => tester.widget(
  find.descendant(
    of: find.widgetWithText(TextField, label),
    matching: find.byType(EditableText),
  ),
);

void main() {
  testWidgets('빈 칸이 있으면 그 칸으로 화면을 옮기고 커서를 둔다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalRoomStore();
    final room = await store.createRoom('모임', '민수');
    await tester.pumpWidget(
      MaterialApp(
        home: ExpensePage(store: store, room: room),
      ),
    );
    // 항목을 여러 개 만들어 화면이 길어지게 한다.
    for (var i = 0; i < 5; i++) {
      await tester.scrollUntilVisible(
        find.text('항목 추가'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('항목 추가'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('항목 추가'));
      await tester.pumpAndSettle();
    }
    // 맨 아래로 내려가 저장을 누른다. 지출 이름 칸은 화면 밖에 있다.
    await tester.scrollUntilVisible(
      find.text('저장하고 방으로'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '장소 또는 지출 이름'), findsNothing);
    await tester.tap(find.text('저장하고 방으로'));
    await tester.pumpAndSettle();

    expect(find.text('지출 이름과 항목을 입력해주세요.'), findsOneWidget);
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    final title = find.widgetWithText(TextField, '장소 또는 지출 이름');
    expect(title, findsOneWidget);
    expect(tester.getRect(title).top, greaterThanOrEqualTo(0));
    expect(_field(tester, '장소 또는 지출 이름').focusNode.hasFocus, isTrue);
  });
}
