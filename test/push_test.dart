import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toong/app.dart';
import 'package:toong/domain/models.dart';
import 'package:toong/domain/settlement.dart';
import 'package:toong/push.dart';

import 'account_test.dart' show setup;

class FakePush implements Push {
  final sent = <String>[];
  @override
  Future<void> transferPaid(Room room, Transfer transfer) async =>
      sent.add('${transfer.from}->${transfer.to} ${transfer.amount}');
}

void main() {
  testWidgets('송금 완료로 표시하면 상대방 알림을 보내고, 풀 때는 보내지 않는다', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final fake = FakePush();
    push = fake;
    addTearDown(() => push = NoPush());
    final (store, room, _, _) = await setup();
    final [minsu, jisu, _] = room.members;
    await tester.pumpWidget(
      MaterialApp(home: SettlementPage(store: store, room: room)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('민수 → 지수 송금 완료 표시'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(fake.sent, ['${minsu.id}->${jisu.id} 15000']);

    await tester.tap(find.byTooltip('민수 → 지수 송금 완료 풀기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(fake.sent, hasLength(1));
  });

  test('푸시 알림 id는 다른 알림 id와 겹치지 않는 범위', () {
    for (final key in ['a', 'msg-1', '0:1797155202275%abc']) {
      final id = pushNotificationId(key);
      expect(id, inInclusiveRange(2000000000, 2099999999));
    }
  });
}
