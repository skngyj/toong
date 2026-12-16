import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toong/app.dart';
import 'package:toong/domain/models.dart';

import 'draw_test.dart' show roomWithRemainder;

/// 돌림판 화면의 이름은 회전 각도로 계산하고, 저장값은 미리 뽑은 사람이다.
/// 둘이 어긋나지 않는지 실제 난수로 여러 번 돌려 확인한다.
void main() {
  testWidgets('돌림판이 보여준 사람과 확인으로 저장되는 사람이 같다(난수 40가지)', (tester) async {
    final (_, room) = await roomWithRemainder();
    final item = room.expenses.single.items.single;
    final bad = <String>[];
    for (var seed = 0; seed < 40; seed++) {
      drawRandom = Random(seed);
      Object? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showDialog<Object?>(
                    context: context,
                    builder: (_) => DrawDialog(room: room, item: item),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('돌리기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('돌리기'));
      for (var i = 0; i < 200; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final shown = tester
          .widget<Text>(find.byKey(const Key('draw-slot')))
          .data;
      await tester.tap(find.widgetWithText(FilledButton, '확인'));
      await tester.pumpAndSettle();
      final r = result as ({String memberId, Map<String, int>? odds});
      final got = room.memberName(r.memberId);
      if (shown != got) bad.add('seed $seed shown $shown got $got');
    }
    expect(bad, isEmpty);
  });
}
