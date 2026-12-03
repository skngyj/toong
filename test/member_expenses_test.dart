import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';
import 'package:toong/domain/models.dart';

Matcher throwsMessage(String message) =>
    throwsA(isA<StateError>().having((e) => e.message, 'message', message));

Expense snack(String id, String payer, List<String> eaters) => Expense(
  id: id,
  title: '분식',
  payerId: payer,
  items: [LineItem(id: '$id-1', name: '떡볶이', amount: 9000, memberIds: eaters)],
);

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

  test('방장이 허용해야 참여자가 지출을 추가하고, 자기 지출만 고친다', () async {
    final [minsu, jisu, hyunwoo] = room.members;
    final mine = snack('e1', jisu.id, [minsu.id, jisu.id]);
    await expectLater(
      as('a2', () => store.putExpense(room, mine)),
      throwsMessage('방장이 참여자 지출 추가를 허용하지 않았어요.'),
    );
    await expectLater(
      as('a2', () => store.setMemberExpenses(room, true)),
      throwsA(isA<StateError>()),
    );

    room = await store.setMemberExpenses(room, true);
    room = await as('a2', () => store.putExpense(room, mine));
    expect(room.expenses.single.addedBy, jisu.id);

    // 지수는 자기 지출을 고친다. 추가한 사람은 바뀌지 않는다.
    room = await as(
      'a2',
      () => store.putExpense(
        room,
        Expense(
          id: 'e1',
          title: '분식집',
          payerId: jisu.id,
          items: mine.items,
          addedBy: hyunwoo.id,
        ),
      ),
    );
    expect(room.expenses.single.title, '분식집');
    expect(room.expenses.single.addedBy, jisu.id);

    // 현우는 지수 지출을 못 고치지만 새 지출은 추가한다.
    await expectLater(
      as('a3', () => store.putExpense(room, mine)),
      throwsMessage('다른 사람이 추가한 지출은 고칠 수 없어요.'),
    );
    room = await as(
      'a3',
      () => store.putExpense(room, snack('e2', hyunwoo.id, [hyunwoo.id])),
    );
    expect(room.expenses.map((e) => e.addedBy), [jisu.id, hyunwoo.id]);
    expect(room.canEditExpense('a3', room.expenses.first), isFalse);
    expect(room.canEditExpense(owner, room.expenses.first), isTrue);

    // 방장이 지출을 저장해도 허용 설정과 추가한 사람이 남는다.
    room = await store.saveRoom(room.copyWith(expenses: room.expenses));
    expect(room.memberExpenses, isTrue);
    expect(Room.decode(room.encode()).expenses.first.addedBy, jisu.id);

    // 끄면 다시 막힌다.
    room = await store.setMemberExpenses(room, false);
    await expectLater(
      as('a2', () => store.putExpense(room, snack('e3', jisu.id, [jisu.id]))),
      throwsMessage('방장이 참여자 지출 추가를 허용하지 않았어요.'),
    );
  });

  testWidgets('방장이 스위치를 켜면 참여자 화면에 지출 추가 버튼이 생긴다', (tester) async {
    tester.view.physicalSize = const Size(1080, 3400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: RoomPage(store: store, roomId: room.id),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('참여자도 지출 추가'), findsOneWidget);
    await tester.tap(find.text('참여자도 지출 추가'));
    await tester.pumpAndSettle();
    expect((await store.getRoom(room.id)).memberExpenses, isTrue);

    // 지수 화면: 스위치는 없고 지출 추가 버튼과 안내가 보인다.
    await prefs.setString('toong_actor_id', 'a2');
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: RoomPage(store: store, roomId: room.id),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('참여자도 지출 추가'), findsNothing);
    expect(find.textContaining('방장이 허용해서 나도 지출을 추가할 수 있어요'), findsOneWidget);
    await tester.tap(find.text('지출 추가'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '편의점');
    await tester.enterText(find.byType(TextField).at(1), '음료');
    await tester.enterText(find.byType(TextField).at(2), '3000');
    await tester.tap(find.text('지수').last);
    await tester.scrollUntilVisible(
      find.text('저장하고 방으로'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('저장하고 방으로'));
    await tester.pumpAndSettle();
    expect(find.textContaining('지수 추가'), findsOneWidget);
    final saved = (await store.getRoom(room.id)).expenses.single;
    expect(saved.addedBy, room.members[1].id);
  });
}
