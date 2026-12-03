import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/data/room_store.dart';
import 'package:toong/domain/ledger.dart';
import 'package:toong/domain/models.dart';
import 'package:toong/domain/record.dart';
import 'package:toong/domain/settlement.dart';
import 'package:toong/fun.dart';

class _Fixed implements Random {
  _Fixed(this.value);
  final int value;
  @override
  int nextInt(int max) => value % max;
  @override
  double nextDouble() => 0;
  @override
  bool nextBool() => false;
}

class _Sound implements FanfareSound {
  final played = <FanfareKind>[];
  @override
  Future<void> play(FanfareKind kind) async => played.add(kind);
}

/// 민수(방장)·지수·현우. 삼겹살 10,000원(셋, 잔돈 1원), 콜라 5,001원(민수·지수, 잔돈 1원).
Future<(LocalRoomStore, Room)> twoRemainders() async {
  SharedPreferences.setMockInitialValues({});
  final store = LocalRoomStore();
  final prefs = await SharedPreferences.getInstance();
  var room = await store.createRoom('모임', '민수');
  final owner = prefs.getString('toong_actor_id')!;
  for (final (actor, name) in [('a2', '지수'), ('a3', '현우')]) {
    await prefs.setString('toong_actor_id', actor);
    room = await store.joinRoom(room.code, name);
  }
  await prefs.setString('toong_actor_id', owner);
  final ids = room.members.map((m) => m.id).toList();
  room = await store.saveRoom(
    room.copyWith(
      expenses: [
        Expense(
          id: 'e1',
          title: '고깃집',
          payerId: ids.first,
          items: [
            LineItem(id: 'i1', name: '삼겹살', amount: 10000, memberIds: ids),
            LineItem(
              id: 'i2',
              name: '콜라',
              amount: 5001,
              memberIds: [ids[0], ids[1]],
            ),
          ],
        ),
      ],
    ),
  );
  return (store, room);
}

void main() {
  late _Sound sound;
  setUp(() {
    sound = _Sound();
    fanfareSound = sound;
  });
  tearDown(() => fanfareSound = const SilentFanfare());

  test('골든벨을 울린 사람은 먹지 않은 메뉴의 잔돈도 내고, 정산서에 남는다', () async {
    final (_, room) = await twoRemainders();
    final hyunwoo = room.members[2].id;
    final rung = room.copyWith(
      expenses: [
        for (final e in room.expenses)
          e.withItems([
            for (final i in e.items) i.withRemainder(hyunwoo, goldenBell: true),
          ]),
      ],
    );
    expect(rung.goldenBell, (memberId: hyunwoo, total: 2));
    expect(rung.remainderEmperor, hyunwoo);
    expect(rung.usesMember(hyunwoo), isTrue);
    // 현우: 삼겹살 3,333원 + 잔돈 2원(콜라는 안 먹었지만 잔돈은 낸다).
    expect(calculateSettlement(rung).owed[hyunwoo], 3335);
    expect(entriesFromRoom(rung, hyunwoo).single.amount, 3335);
    final text = buildRecordText(rung);
    expect(
      text,
      contains('콜라 5,001원 · 민수, 지수 (각 2,500원) · 잔돈 1원 현우 부담 (잔돈 골든벨)'),
    );
    expect(text, contains('잔돈 골든벨: 현우 님이 잔돈 2원을 냄'));
    final back = Room.fromJson(rung.toJson());
    expect(back.expenses.single.items.last.remainderGoldenBell, isTrue);
    // 한 항목을 다시 정하면 그 항목의 골든벨 표시는 빠진다.
    final redone = rung.expenses.single.items.first.withRemainder(
      room.members.first.id,
    );
    expect(redone.remainderGoldenBell, isFalse);
  });

  testWidgets('골든벨을 울리면 연출 뒤 고른 사람이 모든 잔돈을 낸다', (tester) async {
    final (store, room) = await twoRemainders();
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: RemainderPage(store: store, room: room, canEdit: true),
      ),
    );
    // 이미 지수로 정해 둔 삼겹살 잔돈도 골든벨이 가져간다.
    await tester.tap(find.widgetWithText(ChoiceChip, '지수').first);
    await tester.pumpAndSettle();
    expect(find.text('지수 님이 1원 부담'), findsOneWidget);
    expect(find.text('다시 추첨'), findsOneWidget);

    await tester.tap(find.text('울리기'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('잔돈의 황제님이\n골든벨을 울렸습니다'), findsOneWidget);
    expect(sound.played, [FanfareKind.goldenBell]);
    // 한 번 크게 뜨고 저절로 사라진다.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('잔돈의 황제님이\n골든벨을 울렸습니다'), findsNothing);
    expect(find.text('누가 골든벨을 울렸나요?'), findsOneWidget);
    await tester.tap(find.widgetWithText(SimpleDialogOption, '현우'));
    await tester.pumpAndSettle();

    final saved = await store.getRoom(room.id);
    final hyunwoo = saved.members[2].id;
    expect(saved.goldenBell, (memberId: hyunwoo, total: 2));
    expect(find.text('현우 님이 울렸어요 · 잔돈 2원 모두'), findsOneWidget);
    expect(find.text('현우 님이 1원 부담 · 골든벨'), findsNWidgets(2));
    expect(find.text('잔돈 지정 완료'), findsOneWidget);
    expect(find.text('최종 정산 보기'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('추첨으로 한 사람이 잔돈을 모두 내게 되면 잔돈의 황제 연출', (tester) async {
    final (store, room) = await twoRemainders();
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: RemainderPage(store: store, room: room, canEdit: true),
      ),
    );
    // 삼겹살은 민수로 직접, 콜라는 추첨에서 민수(50% · 50%의 첫 칸).
    await tester.tap(find.widgetWithText(ChoiceChip, '민수').first);
    await tester.pumpAndSettle();
    drawRandom = _Fixed(10);
    await tester.tap(find.text('추첨으로 정하기'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('돌리기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('돌리기'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '확인'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('잔돈의 황제 탄생!'), findsOneWidget);
    expect(find.text('민수 님이 잔돈 2원을 모두 내요'), findsOneWidget);
    expect(sound.played, [FanfareKind.emperor]);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('잔돈의 황제 탄생!'), findsNothing);
  });
}
