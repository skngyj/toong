import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';
import 'package:toong/subscription_page.dart';
import 'package:toong/ledger_page.dart';

/// 키보드를 띄운 채(화면 아래 약 330dp) 뒤로 가도 이전 화면이 깨지지 않고 키보드가 닫힌다.
Future<void> backWithKeyboard(WidgetTester tester, Finder field) async {
  await tester.showKeyboard(field);
  tester.view.viewInsets = const FakeViewPadding(bottom: 900);
  await tester.pumpAndSettle();
  expect(tester.testTextInput.isVisible, isTrue);
  await tester.pageBack();
  // 전환 중간 장면에서도 넘침(overflow)이 없어야 한다.
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 40));
  }
  await tester.pumpAndSettle();
  // 화면을 떠나면 키보드가 닫힌다.
  expect(tester.testTextInput.isVisible, isFalse);
  tester.view.resetViewInsets();
  await tester.pumpAndSettle();
}

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({'toong_intro_seen': true}),
  );

  testWidgets('방 코드 입장 화면에서 키보드를 띄운 채 시작 화면으로 돌아간다', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ToongApp(store: LocalRoomStore()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('방 코드로 입장'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    await backWithKeyboard(tester, find.byType(TextFormField).first);
    expect(find.text('새 방 만들기'), findsOneWidget);
  });

  testWidgets('지출 입력에서 키보드를 띄운 채 방 화면으로 돌아간다', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final store = LocalRoomStore();
    final room = await store.createRoom('모임', '민수');
    await tester.pumpWidget(
      MaterialApp(
        home: RoomPage(store: store, roomId: room.id),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('지출 추가'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('지출 추가'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('지출 추가'));
    await tester.pumpAndSettle();
    await backWithKeyboard(tester, find.byType(TextField).first);
    expect(find.text('지출 추가'), findsOneWidget);
  });

  testWidgets('구독 등록과 가계부 기록에서 키보드를 띄운 채 돌아간다', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: SubscriptionListPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('구독 추가'));
    await tester.pumpAndSettle();
    await backWithKeyboard(tester, find.byType(TextField).first);
    expect(find.text('구독 추가'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: LedgerPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('직접 기록'));
    await tester.pumpAndSettle();
    await backWithKeyboard(tester, find.byType(TextField).first);
    expect(find.text('직접 기록'), findsOneWidget);
  });
}
