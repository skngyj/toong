import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';
import 'package:toong/domain/models.dart';

import 'member_expenses_test.dart' show snack, throwsMessage;

void main() {
  late LocalRoomStore store;
  late SharedPreferences prefs;
  late String owner;
  late Room room;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = LocalRoomStore();
    room = await store.createRoom('모임', '민수');
    owner = prefs.getString('toong_actor_id')!;
    for (final (actor, name) in [('a2', '지수'), ('a3', '현우')]) {
      await prefs.setString('toong_actor_id', actor);
      room = await store.joinRoom(room.code, name);
    }
    await prefs.setString('toong_actor_id', owner);
  });

  Future<T> as<T>(String actor, Future<T> Function() run) async {
    await prefs.setString('toong_actor_id', actor);
    try {
      return await run();
    } finally {
      await prefs.setString('toong_actor_id', owner);
    }
  }

  test('방장은 모든 지출을, 참여자는 허용된 방에서 자기 지출만 지운다', () async {
    final [minsu, jisu, hyunwoo] = room.members;
    room = await store.putExpense(room, snack('e1', minsu.id, [minsu.id]));
    room = await store.setMemberExpenses(room, true);
    room = await as(
      'a2',
      () => store.putExpense(room, snack('e2', jisu.id, [jisu.id])),
    );
    room = await as(
      'a3',
      () => store.putExpense(room, snack('e3', hyunwoo.id, [hyunwoo.id])),
    );

    // 현우는 지수가 넣은 지출과 방장 지출을 못 지운다.
    await expectLater(
      as('a3', () => store.deleteExpense(room, 'e2')),
      throwsMessage('다른 사람이 추가한 지출은 지울 수 없어요.'),
    );
    await expectLater(
      as('a3', () => store.deleteExpense(room, 'e1')),
      throwsMessage('다른 사람이 추가한 지출은 지울 수 없어요.'),
    );

    // 지수는 자기 지출을 지운다.
    room = await as('a2', () => store.deleteExpense(room, 'e2'));
    expect(room.expenses.map((e) => e.id), ['e1', 'e3']);
    await expectLater(
      as('a2', () => store.deleteExpense(room, 'e2')),
      throwsMessage('이미 지워진 지출이에요.'),
    );

    // 허용을 끄면 참여자는 자기 지출도 못 지운다. 방장은 지운다.
    room = await store.setMemberExpenses(room, false);
    await expectLater(
      as('a3', () => store.deleteExpense(room, 'e3')),
      throwsMessage('다른 사람이 추가한 지출은 지울 수 없어요.'),
    );
    room = await store.deleteExpense(room, 'e3');
    room = await store.deleteExpense(room, 'e1');
    expect(room.expenses, isEmpty);
  });

  test('얼린 방에서는 못 지우고, 지우면 30일 기한을 새로 센다', () async {
    final [minsu, _, _] = room.members;
    room = await store.putExpense(room, snack('e1', minsu.id, [minsu.id]));
    final before = room.lastActivityAt;
    room = await store.freezeRoom(room);
    await expectLater(
      store.deleteExpense(room, 'e1'),
      throwsA(isA<StateError>()),
    );
    room = await store.thawRoom(room);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    room = await store.deleteExpense(room, 'e1');
    expect(room.expenses, isEmpty);
    expect(room.lastActivityAt.isAfter(before), isTrue);
  });

  testWidgets('지출 수정 화면의 휴지통으로 확인 후 지운다', (tester) async {
    final [minsu, _, _] = room.members;
    room = await store.putExpense(room, snack('e1', minsu.id, [minsu.id]));
    final expense = room.expenses.single;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ExpensePage(
                    store: store,
                    room: room,
                    original: expense,
                    me: minsu.id,
                  ),
                ),
              ),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    expect(find.text('지출 수정'), findsOneWidget);

    // 취소하면 그대로 남는다.
    await tester.tap(find.byTooltip('지출 삭제'));
    await tester.pumpAndSettle();
    expect(find.text('지출을 지울까요?'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect((await store.getRoom(room.id)).expenses, hasLength(1));

    await tester.tap(find.byTooltip('지출 삭제'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(find.text('지출 수정'), findsNothing);
    expect(find.text('「분식」 지출을 지웠어요.'), findsOneWidget);
    expect((await store.getRoom(room.id)).expenses, isEmpty);
  });

  testWidgets('새 지출 화면에는 휴지통이 없다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ExpensePage(store: store, room: room, me: room.members.first.id),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('지출 삭제'), findsNothing);
  });
}
