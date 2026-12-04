import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';
import 'package:toong/domain/models.dart';

Future<void> as(String actor) async =>
    (await SharedPreferences.getInstance()).setString('toong_actor_id', actor);

Expense _expense(String payer, List<String> members) => Expense(
  id: 'e1',
  title: '분식',
  payerId: payer,
  items: [LineItem(id: 'i1', name: '떡볶이', amount: 9000, memberIds: members)],
);

/// 방장 민수가 지수를 이름으로 추가하고, 지수가 들어간 지출을 넣은 방.
Future<(LocalRoomStore, Room)> _room() async {
  SharedPreferences.setMockInitialValues({});
  final store = LocalRoomStore();
  await as('owner');
  var room = await store.createRoom('모임', '민수');
  room = await store.addMember(room, '지수');
  final [owner, jisu] = room.members;
  room = await store.saveRoom(
    room.copyWith(
      expenses: [
        _expense(owner.id, [owner.id, jisu.id]),
      ],
    ),
  );
  return (store, room);
}

void main() {
  group('같은 이름 이어받기', () {
    test('같은 이름이면 미연결 참여자 자리를 이어받는다', () async {
      final (store, room) = await _room();
      final jisu = room.members.last;
      await as('jisu-phone');
      expect(await store.canClaim(room.code, ' 지수 '), isTrue);
      expect(await store.canClaim(room.code, '현우'), isFalse);
      final joined = await store.joinRoom(room.code, '지수', claim: true);
      expect(joined.members, hasLength(2));
      expect(joined.actorMember('jisu-phone')?.id, jisu.id);
      // 이미 연결됐으니 다른 사람은 이어받을 수 없다.
      await as('someone');
      expect(await store.canClaim(room.code, '지수'), isFalse);
      await expectLater(
        store.joinRoom(room.code, '지수', claim: true),
        throwsA(isA<StateError>()),
      );
    });

    test('새로 참여를 고르면 같은 이름의 다른 사람으로 들어간다', () async {
      final (store, room) = await _room();
      await as('other-jisu');
      final joined = await store.joinRoom(room.code, '지수');
      expect(joined.members.map((m) => m.name), ['민수', '지수', '지수']);
      expect(joined.members[1].actorId, isNull);
    });

    testWidgets('입장할 때 이어받을지 묻는다', (tester) async {
      final (store, room) = await tester.runAsync(_room) ?? (throw 'setup');
      await tester.runAsync(() => as('jisu-phone'));
      await tester.pumpWidget(
        MaterialApp(
          home: EntryPage(
            store: store,
            creating: false,
            initialCode: room.code,
          ),
        ),
      );
      await tester.enterText(find.byType(TextFormField).at(1), '지수');
      await tester.runAsync(() async {
        await tester.tap(find.text('입장하기'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(find.text('‘지수’ 님의 정산이 있어요'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('이어받기'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      final saved = await tester.runAsync(() => store.getRoom(room.id));
      expect(saved!.members, hasLength(2));
      expect(saved.actorMember('jisu-phone')?.name, '지수');
    });
  });

  group('방 나가기', () {
    test('지출에 들어간 사람은 미연결로 남고 다시 이어받을 수 있다', () async {
      final (store, room) = await _room();
      await as('jisu-phone');
      final joined = await store.joinRoom(room.code, '지수', claim: true);
      await store.leaveRoom(joined);
      expect(await store.listRooms(), isEmpty);
      await as('owner');
      final after = await store.getRoom(room.id);
      expect(after.members, hasLength(2));
      expect(after.members.last.actorId, isNull);
      expect(after.expenses, hasLength(1));
      await as('jisu-phone');
      expect(await store.canClaim(room.code, '지수'), isTrue);
    });

    test('지출에 없는 사람은 목록에서 빠지고, 방장은 나갈 수 없다', () async {
      final (store, room) = await _room();
      await as('hyunwoo');
      final joined = await store.joinRoom(room.code, '현우');
      await store.leaveRoom(joined);
      await as('owner');
      final after = await store.getRoom(room.id);
      expect(after.members.map((m) => m.name), ['민수', '지수']);
      await expectLater(store.leaveRoom(after), throwsA(isA<StateError>()));
    });
  });
}
