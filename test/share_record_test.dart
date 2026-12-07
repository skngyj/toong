import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/app.dart';
import 'package:toong/domain/bank.dart';
import 'package:toong/domain/models.dart';
import 'package:toong/domain/record.dart';
import 'package:toong/receipt_view.dart';

import 'account_test.dart' show setup;
import 'receipt_image_test.dart' show completed;

void main() {
  test('송금 안내 글에는 송금 목록, 보낸 표시, 받는 계좌가 들어간다', () {
    const ms = [
      Member(id: 'a', name: '민수', actorId: 'x'),
      Member(id: 'b', name: '지수'),
      Member(id: 'c', name: '하나'),
    ];
    final room = Room(
      id: 'r',
      code: 'ABC2345',
      name: '금요일 모임',
      ownerMemberId: 'a',
      members: ms,
      version: 1,
      lastActivityAt: DateTime(2026, 12, 7),
      accounts: const {
        'a': BankAccount(
          bank: 'kakao',
          number: '3333-01-1234567',
          holder: '김민수',
        ),
      },
      paidTransfers: [
        PaidTransfer(
          from: 'b',
          to: 'a',
          amount: 10000,
          by: 'x',
          at: DateTime(2026, 12, 7),
        ),
      ],
      expenses: const [
        Expense(
          id: 'e1',
          title: '고깃집',
          payerId: 'a',
          items: [
            LineItem(
              id: 'i1',
              name: '삼겹살',
              amount: 30000,
              memberIds: ['a', 'b', 'c'],
            ),
          ],
        ),
      ],
    );
    final text = buildTransferText(room);
    expect(text, startsWith('[퉁] 금요일 모임 송금 안내'));
    expect(text, contains('지수 → 민수 10,000원 (보냄)'));
    expect(text, contains('하나 → 민수 10,000원'));
    expect(text, isNot(contains('하나 → 민수 10,000원 (보냄)')));
    expect(text, contains('받는 계좌\n민수: 카카오뱅크 3333-01-1234567 (김민수)'));
  });

  testWidgets('정산 기록을 이미지로 또는 글로 공유한다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final images = <(Uint8List, String)>[];
    final texts = <String>[];
    final oldImage = shareImage;
    final oldText = shareText;
    addTearDown(() {
      shareImage = oldImage;
      shareText = oldText;
    });
    shareImage = (png, name) async => images.add((png, name));
    shareText = (text, {subject}) async => texts.add(text);
    final record = SettlementRecord.fromRoom(completed());
    await tester.pumpWidget(MaterialApp(home: RecordPage(record: record)));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('공유'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('공유'));
    await tester.pumpAndSettle();
    expect(find.text('이미지로 공유'), findsOneWidget);
    await tester.tap(find.text('이미지로 공유'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      for (var i = 0; i < 50 && images.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();
    expect(images, hasLength(1));
    expect(images.single.$2, '퉁_금요일모임_20261126');
    expect(images.single.$1.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);

    await tester.tap(find.text('공유'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('글로 공유'));
    await tester.pumpAndSettle();
    expect(texts, [record.text]);
  });

  testWidgets('정산 완료 화면에서도 공유할 수 있다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final texts = <String>[];
    final oldText = shareText;
    addTearDown(() => shareText = oldText);
    shareText = (text, {subject}) async => texts.add(text);
    final room = completed();
    await tester.pumpWidget(MaterialApp(home: PrintReceiptPage(room: room)));
    // 영수증이 다 나올 때까지 화면을 눌러 넘긴다.
    await tester.tap(find.byType(PrintReceiptPage));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('공유'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('공유'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('글로 공유'));
    await tester.pumpAndSettle();
    expect(texts, [buildRecordText(room)]);
  });

  testWidgets('정산 결과 화면에서 송금 안내를 공유한다', (tester) async {
    final (store, room, _, _) = await setup();
    final texts = <String>[];
    final oldText = shareText;
    addTearDown(() => shareText = oldText);
    shareText = (text, {subject}) async => texts.add(text);
    await tester.pumpWidget(
      MaterialApp(
        home: SettlementPage(store: store, room: room),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('결과 공유'));
    await tester.pumpAndSettle();
    expect(texts, hasLength(1));
    expect(texts.single, startsWith('[퉁] ${room.name} 송금 안내'));
    expect(texts.single, contains('민수 → 지수'));

    await tester.ensureVisible(find.text('송금 안내 공유'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('송금 안내 공유'));
    await tester.pumpAndSettle();
    expect(texts, hasLength(2));
  });
}
