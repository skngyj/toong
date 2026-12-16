import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/data/record_store.dart';
import 'package:toong/data/room_store.dart';
import 'package:toong/domain/models.dart';
import 'package:toong/domain/record.dart';

Matcher throwsMessage(Object message) =>
    throwsA(isA<StateError>().having((e) => e.message, 'message', message));

Expense meal(String payerId, {List<String>? memberIds, int amount = 10000}) =>
    Expense(
      id: 'meal',
      title: '식사',
      payerId: payerId,
      items: [
        LineItem(
          id: 'menu',
          name: '메뉴',
          amount: amount,
          memberIds: memberIds ?? [payerId],
        ),
      ],
    );

void main() {
  late DateTime now;
  late LocalRoomStore store;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2026, 11, 11, 12);
    store = LocalRoomStore(clock: () => now);
  });

  group('30일 삭제', () {
    test('입력이 없으면 30일 뒤 삭제되고, 입력하면 다시 센다', () async {
      var room = await store.createRoom('모임', '민수');
      expect(room.expiresAt, now.add(const Duration(days: 30)));
      now = now.add(const Duration(days: 29));
      room = await store.saveRoom(
        room.copyWith(expenses: [meal(room.ownerMemberId)]),
      );
      expect(room.remainingAt(now), roomInactiveLimit);
      now = now.add(roomInactiveLimit);
      await expectLater(
        store.getRoom(room.id),
        throwsMessage(roomExpiredMessage),
      );
      expect(await store.listRooms(), isEmpty);
    });
  });

  group('방 얼리기', () {
    test('얼리면 녹일 때까지 누구도 입력·입장할 수 없고, 녹이면 다시 된다', () async {
      final room = await store.createRoom('모임', '민수');
      now = now.add(const Duration(days: 3));
      final frozen = await store.freezeRoom(room);
      expect(frozen.isFrozen, isTrue);
      // 얼린 것도 입력으로 쳐서 30일을 다시 센다.
      expect(frozen.expiresAt, now.add(roomInactiveLimit));

      await expectLater(
        store.saveRoom(frozen.copyWith(expenses: [meal(room.ownerMemberId)])),
        throwsMessage(roomFrozenMessage),
      );
      final owner = prefs.getString('toong_actor_id')!;
      await prefs.setString('toong_actor_id', 'friend');
      await expectLater(
        store.joinRoom(room.code, '지수'),
        throwsMessage(roomFrozenMessage),
      );
      await prefs.setString('toong_actor_id', owner);

      final thawed = await store.thawRoom(frozen);
      expect(thawed.isFrozen, isFalse);
      final saved = await store.saveRoom(
        thawed.copyWith(expenses: [meal(room.ownerMemberId)]),
      );
      expect(saved.total, 10000);
    });

    test('얼려도 30일 동안 녹이지 않으면 삭제된다', () async {
      final frozen = await store.freezeRoom(await store.createRoom('모임', '민수'));
      now = now.add(roomInactiveLimit);
      await expectLater(
        store.thawRoom(frozen),
        throwsMessage(roomExpiredMessage),
      );
    });

    test('얼릴 수 있는 방 수에 제한이 없다', () async {
      for (final name in ['하나', '둘', '셋', '넷']) {
        final frozen = await store.freezeRoom(
          await store.createRoom(name, '민수'),
        );
        expect(frozen.isFrozen, isTrue);
      }
    });
  });

  group('정산 완료', () {
    test('지출이 없거나 잔돈이 남으면 완료할 수 없다', () async {
      final room = await store.createRoom('모임', '민수');
      await expectLater(
        store.completeRoom(room),
        throwsMessage(contains('지출이 없는 방')),
      );
      await prefs.setString('toong_actor_id', 'friend');
      final joined = await store.joinRoom(room.code, '지수');
      await prefs.setString('toong_actor_id', room.members.single.actorId!);
      final withRemainder = await store.saveRoom(
        joined.copyWith(
          expenses: [
            meal(
              room.ownerMemberId,
              amount: 10001,
              memberIds: joined.members.map((m) => m.id).toList(),
            ),
          ],
        ),
      );
      await expectLater(
        store.completeRoom(withRemainder),
        throwsMessage(contains('잔돈')),
      );
    });

    test('완료하면 수정·입장이 막히고 12시간 뒤 삭제되며 복제는 된다', () async {
      final room = await store.createRoom('모임', '민수');
      final saved = await store.saveRoom(
        room.copyWith(expenses: [meal(room.ownerMemberId)]),
      );
      now = now.add(const Duration(hours: 1));
      final done = await store.completeRoom(saved);
      expect(done.completedAt, now);
      expect(done.expiresAt, now.add(roomCompletedLimit));

      await expectLater(
        store.saveRoom(done.copyWith(expenses: [])),
        throwsMessage(roomCompletedMessage),
      );
      await expectLater(
        store.freezeRoom(done),
        throwsMessage(roomCompletedMessage),
      );
      await expectLater(
        store.completeRoom(done),
        throwsMessage(roomCompletedMessage),
      );

      final clone = await store.cloneRoom(done);
      expect(clone.isCompleted, isFalse);
      expect(clone.total, 10000);

      now = now.add(const Duration(hours: 11, minutes: 59));
      expect((await store.getRoom(done.id)).isCompleted, isTrue);
      now = now.add(const Duration(minutes: 1));
      await expectLater(
        store.getRoom(done.id),
        throwsMessage(roomExpiredMessage),
      );
      expect((await store.listRooms()).single.id, clone.id);
    });
  });

  group('정산 기록', () {
    Room example() {
      const a = Member(id: 'a', name: 'A', actorId: 'actor-a');
      const b = Member(id: 'b', name: 'B', actorId: 'actor-b');
      const c = Member(id: 'c', name: 'C', actorId: 'actor-c');
      return Room(
        id: 'room',
        code: 'ABC1234',
        name: '저녁 모임',
        ownerMemberId: 'a',
        members: const [a, b, c],
        expenses: const [
          Expense(
            id: 'e1',
            title: '음식점',
            payerId: 'a',
            items: [
              LineItem(id: 'i1', name: '스테이크', amount: 25000, memberIds: ['a']),
              LineItem(id: 'i2', name: '파스타', amount: 20000, memberIds: ['b']),
              LineItem(id: 'i3', name: '샐러드', amount: 15000, memberIds: ['c']),
            ],
          ),
          Expense(
            id: 'e2',
            title: '노래방',
            payerId: 'b',
            items: [
              LineItem(
                id: 'i4',
                name: '이용료',
                amount: 30001,
                memberIds: ['a', 'b', 'c'],
                remainderMemberId: 'b',
              ),
            ],
          ),
        ],
        version: 3,
        lastActivityAt: DateTime.utc(2026, 11, 11, 12),
        completedAt: DateTime.utc(2026, 11, 11, 13),
      );
    }

    test('모든 거래와 최종 송금을 텍스트로 남긴다', () {
      final text = buildRecordText(example());
      expect(text, startsWith('[퉁 정산 기록] 저녁 모임 (방 코드 ABC1234)'));
      expect(text, contains('방장 A'));
      expect(text, contains('참여자: A, B, C'));
      expect(text, contains('총액: 90,001원'));
      expect(text, contains('1. 음식점 · 결제 A · 60,000원'));
      expect(text, contains('   - 스테이크 25,000원 · A'));
      expect(text, contains('2. 노래방 · 결제 B · 30,001원'));
      expect(
        text,
        contains('   - 이용료 30,001원 · A, B, C (각 10,000원) · 잔돈 1원 B 부담'),
      );
      expect(text, contains('- A: 결제 60,000원 · 부담 35,000원 · +25,000원'));
      expect(text, contains('- B: 결제 30,001원 · 부담 30,001원 · 0원'));
      expect(text, contains('- C: 결제 0원 · 부담 25,000원 · -25,000원'));
      expect(text, endsWith('최종 송금\n- C → A 25,000원'));
    });

    test('완료된 방만 기기에 한 번 저장하고 지울 수 있다', () async {
      final records = RecordStore();
      final room = await store.createRoom('모임', '민수');
      await records.keep(room);
      expect(await records.list(), isEmpty);

      await records.keep(example());
      await records.keep(example());
      final saved = (await records.list()).single;
      expect(saved.name, '저녁 모임');
      expect(saved.text, buildRecordText(example()));

      await records.remove(saved.roomId);
      expect(await records.list(), isEmpty);
    });
  });

  test('방 링크는 방 코드를 담고, 방 링크가 아닌 주소는 걸러낸다', () {
    expect(roomLink('ABC2345'), 'https://skngyj.github.io/toong/?c=ABC2345');
    expect(appLink('ABC2345'), 'toong://join/ABC2345');
    expect(codeFromLink(Uri.parse(roomLink('abc2345'))), 'ABC2345');
    expect(
      codeFromLink(Uri.parse('https://skngyj.github.io/toong/?c=AB')),
      isNull,
    );
    expect(codeFromLink(Uri.parse('https://example.com/?c=ABC2345')), isNull);
    expect(
      codeFromLink(Uri.parse('https://toong.kro.kr/?c=abc2345')),
      'ABC2345',
    );
    expect(
      codeFromLink(Uri.parse('https://toong.kro.kr/app/?c=ABC2345')),
      isNull,
    );
    expect(codeFromLink(Uri.parse('toong://join/abc2345')), 'ABC2345');
    expect(codeFromLink(Uri.parse('toong://join/A1B2C3D4')), 'A1B2C3D4');
    expect(codeFromLink(Uri.parse('toong://join')), isNull);
    expect(codeFromLink(Uri.parse('toong://join/AB')), isNull);
    expect(codeFromLink(Uri.parse('toong://other/ABC2345')), isNull);
    expect(codeFromLink(Uri.parse('https://join/ABC2345')), isNull);
  });

  test('방장이 아니면 방을 삭제할 수 없다', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalRoomStore();
    final room = await store.createRoom('모임', '민수');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('toong_actor_id', 'someone-else');
    expect(() => store.deleteRoom(room), throwsA(isA<StateError>()));
  });

  test('완료 기록에 방 전체를 담아 두고, 예전 기록도 읽는다', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalRoomStore();
    var room = await store.createRoom('모임', '민수');
    final me = room.members.single.id;
    room = await store.saveRoom(
      room.copyWith(
        expenses: [
          Expense(
            id: 'e1',
            title: '분식',
            payerId: me,
            items: [
              LineItem(id: 'i1', name: '떡볶이', amount: 5000, memberIds: [me]),
            ],
          ),
        ],
      ),
    );
    room = await store.completeRoom(room);
    final record = SettlementRecord.fromRoom(room);
    final back = SettlementRecord.decode(record.encode());
    expect(back.room!.expenses.single.title, '분식');
    expect(back.room!.completedAt, room.completedAt);

    final old = SettlementRecord.decode(
      '{"room_id":"r","name":"옛 방","completed_at":"2026-11-01T00:00:00Z","text":"[퉁 정산 기록] 옛 방"}',
    );
    expect(old.room, isNull);
    expect(old.text, startsWith('[퉁 정산 기록]'));
  });
}
