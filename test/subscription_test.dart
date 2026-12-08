import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toong/data/ledger_store.dart';
import 'package:toong/data/subscription_store.dart';
import 'package:toong/domain/bank.dart';
import 'package:toong/domain/subscription.dart';
import 'package:toong/reminders.dart';
import 'package:toong/subscription_page.dart';

class FakeReminders implements Reminders {
  final scheduled = <String>[];
  final cancelled = <String>[];
  final shown = <String>[];
  int asked = 0;

  /// 권한을 물었을 때 사용자가 허용하는지.
  bool allow = true;
  @override
  Future<bool> requestPermission() async {
    asked++;
    if (allow) on = true;
    return allow;
  }

  bool? on = true;
  @override
  Future<bool?> enabled() async => on;

  @override
  Future<void> schedule(Subscription sub, {DateTime? now}) async =>
      scheduled.add(sub.id);
  @override
  Future<void> cancel(Subscription sub) async => cancelled.add(sub.id);
  @override
  Future<void> showNow(Subscription sub) async => shown.add(sub.id);
}

/// 넷플릭스 17,000원, 매달 31일 오후 9시. 민수(나)가 결제하고 지수·현우와 나눈다.
Subscription netflix({
  String me = 'm1',
  String payer = 'm1',
  Map<String, int>? shares,
  BankAccount? account,
  DateTime? created,
  DateTime? hyunwooJoined,
  String? jisuUntil,
}) => Subscription(
  id: 's1',
  name: '넷플릭스',
  amount: 17000,
  day: 31,
  hour: 21,
  minute: 0,
  members: [
    const SubscriptionMember(id: 'm1', name: '민수'),
    SubscriptionMember(id: 'm2', name: '지수', until: jisuUntil),
    SubscriptionMember(id: 'm3', name: '현우', joinedAt: hyunwooJoined),
  ],
  payerId: payer,
  meId: me,
  createdAt: created ?? DateTime(2026, 9, 5),
  shares: shares,
  payerAccount: account,
);

void main() {
  group('정기 구독 계산', () {
    test('결제일이 없는 달은 마지막 날, 윤년 2월도 맞춘다', () {
      expect(billingDate(2026, 2, 31), DateTime(2026, 2, 28));
      expect(billingDate(2028, 2, 31), DateTime(2028, 2, 29));
      expect(billingDate(2026, 4, 31), DateTime(2026, 4, 30));
      expect(billingDate(2026, 5, 31), DateTime(2026, 5, 31));
      final next = upcomingBillings(netflix(), DateTime(2026, 11, 30, 22), 4);
      expect(next, [
        DateTime(2026, 12, 31, 21),
        DateTime(2027, 1, 31, 21),
        DateTime(2027, 2, 28, 21),
        DateTime(2027, 3, 31, 21),
      ]);
      // 결제일 당일 알림 시각 전이면 오늘이 첫 알림이다.
      expect(
        upcomingBillings(netflix(), DateTime(2026, 12, 31, 9), 1).single,
        DateTime(2026, 12, 31, 21),
      );
    });

    test('똑같이 나누면 잔돈은 결제하는 사람이 내고, 직접 정할 수도 있다', () {
      final s = netflix();
      expect(s.shareOf, {'m1': 5668, 'm2': 5666, 'm3': 5666});
      expect(s.senders.map((m) => m.name), ['지수', '현우']);
      final custom = netflix(shares: {'m1': 7000, 'm2': 10000, 'm3': 0});
      expect(custom.senders.map((m) => m.name), ['지수']);
      expect(netflix(me: 'm2').myShare, 5666);
    });

    test('알림과 요청 글', () {
      expect(
        billingMessage(netflix(), DateTime(2026, 11, 30)).body,
        '지수·현우 님에게 각 5,666원 받을 차례예요.',
      );
      expect(
        billingMessage(netflix(me: 'm2'), DateTime(2026, 11, 30)).body,
        '5,666원을 민수 님에게 보낼 날이에요.',
      );
      expect(reminderMessage(netflix()).title, '내일은 넷플릭스 결제일이에요');
      final s = netflix(
        account: const BankAccount(
          bank: 'kakao',
          number: '3333-01-1234567',
          holder: '김민수',
        ),
      ).markPaid('2026-11', 'm2', true);
      expect(
        requestText(s, DateTime(2026, 11)),
        '[퉁] 11월 넷플릭스 17,000원 정산\n'
        '- 지수 5,666원 (30일, 보냄)\n'
        '- 현우 5,666원 (30일)\n'
        '민수 님에게 보내주세요.\n'
        '카카오뱅크 3333-01-1234567 김민수',
      );
      expect(Subscription.fromJson(s.toJson()).paidIn('2026-11'), {'m1', 'm2'});
    });
  });

  group('합류한 날과 마지막 달', () {
    // 현우는 11월 3일에 합류, 지수는 12월까지만 함께 쓴다.
    Subscription mixed({String me = 'm1'}) => netflix(
      me: me,
      hyunwooJoined: DateTime(2026, 11, 3),
      jisuUntil: '2026-12',
    );

    test('그 달 함께 쓰는 사람끼리 나누고, 사람마다 받을 날이 다르다', () {
      final s = mixed();
      expect(s.shareIn(2026, 10), {'m1': 8500, 'm2': 8500, 'm3': 0});
      expect(s.duesIn(2026, 10).map((d) => (d.member.name, d.date, d.amount)), [
        ('지수', DateTime(2026, 10, 31), 8500),
      ]);
      // 11월: 현우는 합류한 3일에 첫 달 몫을 다 내고, 지수는 결제일에 낸다.
      expect(s.duesIn(2026, 11).map((d) => (d.member.name, d.date, d.amount)), [
        ('현우', DateTime(2026, 11, 3), 5666),
        ('지수', DateTime(2026, 11, 30), 5666),
      ]);
      expect(s.duesIn(2026, 12).first.date, DateTime(2026, 12, 3));
      // 지수가 빠진 1월부터는 둘이 나눈다.
      expect(s.shareIn(2027, 1), {'m1': 8500, 'm2': 0, 'm3': 8500});
      expect(s.duesIn(2027, 1).map((d) => d.member.name), ['현우']);
      final back = Subscription.fromJson(s.toJson());
      expect(back.members[2].joinedAt, DateTime(2026, 11, 3));
      expect(back.members[1].until, '2026-12');
      expect(back.members[0].joinedAt, isNull);
    });

    test('날짜가 지났는데 받지 못한 돈을 모은다', () {
      final s = mixed().markPaid('2026-09', 'm2', true);
      expect(
        s.overdue(DateTime(2026, 11, 10)).map((d) => (d.member.name, d.date)),
        [('지수', DateTime(2026, 10, 31)), ('현우', DateTime(2026, 11, 3))],
      );
    });

    test('받을 날마다 알리고, 다음 날까지 받지 못했으면 한 번 더 알린다', () {
      var s = mixed();
      List<(DateTime, String)> alerts() => [
        for (final a in subscriptionAlerts(
          s,
          DateTime(2026, 11, 10, 22),
          months: 1,
        ))
          (a.at, a.body),
      ];
      expect(alerts(), [
        (DateTime(2026, 11, 30, 21), '지수 님에게 5,666원 받을 차례예요.'),
        (
          DateTime(2026, 12, 1, 21),
          '지수 님 5,666원을 어제 받기로 했어요. 받았으면 앱에서 받음으로 표시해주세요.',
        ),
        (DateTime(2026, 12, 3, 21), '현우 님에게 5,666원 받을 차례예요.'),
        (
          DateTime(2026, 12, 4, 21),
          '현우 님 5,666원을 어제 받기로 했어요. 받았으면 앱에서 받음으로 표시해주세요.',
        ),
        (DateTime(2026, 12, 31, 21), '지수 님에게 5,666원 받을 차례예요.'),
        (
          DateTime(2027, 1, 1, 21),
          '지수 님 5,666원을 어제 받기로 했어요. 받았으면 앱에서 받음으로 표시해주세요.',
        ),
      ]);
      // 현우가 12월 몫을 미리 보내면 다음 날 알림이 빠진다.
      s = s.markPaid('2026-12', 'm3', true);
      expect(
        alerts().map((a) => a.$1),
        isNot(contains(DateTime(2026, 12, 4, 21))),
      );
      // 나눠 내는 현우는 매달 자기가 보낼 날(3일)에만 알림을 받는다.
      s = mixed(me: 'm3');
      expect(alerts().map((a) => a.$1), [DateTime(2026, 12, 3, 21)]);
      expect(alerts().single.$2, '5,666원을 민수 님에게 보낼 날이에요.');
    });

    test('중간에 합류한 사람의 가계부는 합류한 날부터 매달 그 날에 적는다', () async {
      SharedPreferences.setMockInitialValues({});
      final store = SubscriptionStore();
      await store.save(mixed(me: 'm3'));
      expect(await store.importToLedger(now: DateTime(2026, 12, 5)), 2);
      expect(
        (await LedgerStore().list()).map((e) => (e.date, e.amount)),
        unorderedEquals([
          (DateTime(2026, 11, 3), 5666),
          (DateTime(2026, 12, 3), 5666),
        ]),
      );
    });
  });

  testWidgets('결제하는 사람은 받을 날·지난 날·못 받은 돈을 한눈에 본다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final original = reminders;
    reminders = FakeReminders();
    addTearDown(() => reminders = original);
    await SubscriptionStore().save(
      netflix(hyunwooJoined: DateTime(2026, 11, 3))
          .markPaid('2026-09', 'm2', true),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SubscriptionDetailPage(id: 's1', now: DateTime(2026, 11, 10, 9)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('11월 받을 돈'), findsOneWidget);
    expect(find.text('2명 중 0명 받음 · 남은 금액 11,332원'), findsOneWidget);
    expect(find.text('3일 · 5,666원 · 7일 지남'), findsOneWidget);
    expect(find.text('30일 · 5,666원 · D-20'), findsOneWidget);
    expect(find.text('지난달까지 못 받은 돈'), findsOneWidget);
    expect(find.text('10월 31일 · 8,500원 · 10일 지남'), findsOneWidget);

    // 지난달 몫을 받음으로 표시하면 목록에서 빠진다.
    await tester.tap(find.text('10월 31일 · 8,500원 · 10일 지남'));
    await tester.pumpAndSettle();
    expect(find.text('지난달까지 못 받은 돈'), findsNothing);
    expect(
      (await SubscriptionStore().get('s1'))!.paidIn('2026-10'),
      contains('m2'),
    );
  });

  test('지난 결제일마다 내 몫을 가계부에 한 번씩 넣는다', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SubscriptionStore();
    final saved = await store.save(netflix(me: 'm2'));
    expect(saved.notifyBase, 1);
    // 같은 구독을 다시 저장해도 알림 id는 그대로다.
    expect((await store.save(netflix(me: 'm2'))).notifyBase, 1);

    // 9월 5일 등록 → 9월 30일, 10월 31일 두 번.
    expect(await store.importToLedger(now: DateTime(2026, 11, 15)), 2);
    final ledger = LedgerStore();
    final entries = await ledger.list();
    expect(
      entries.map((e) => (e.date, e.amount, e.category, e.title)),
      unorderedEquals([
        (DateTime(2026, 9, 30), 5666, '구독', '넷플릭스'),
        (DateTime(2026, 10, 31), 5666, '구독', '넷플릭스'),
      ]),
    );
    // 다시 해도 늘지 않고, 지운 기록은 다시 생기지 않는다.
    await ledger.remove(entries.first.id);
    expect(await store.importToLedger(now: DateTime(2026, 11, 20)), 0);
    expect(await ledger.list(), hasLength(1));
    expect(await store.importToLedger(now: DateTime(2026, 11, 30)), 1);
  });

  testWidgets('구독을 등록하면 알림을 예약하고, 이번 달 낸 사람을 체크하고 요청 글을 복사한다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = FakeReminders();
    final original = reminders;
    reminders = fake;
    addTearDown(() => reminders = original);
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );

    await tester.pumpWidget(const MaterialApp(home: SubscriptionListPage()));
    await tester.pumpAndSettle();
    expect(find.text('아직 등록한 구독이 없어요.'), findsOneWidget);
    await tester.tap(find.text('구독 추가'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, '구독 이름'), '유튜브');
    await tester.enterText(
      find.widgetWithText(TextField, '한 달 금액 (원)'),
      '14900',
    );
    await tester.enterText(find.widgetWithText(TextField, '이름 2'), '지수');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();

    final sub = (await SubscriptionStore().list()).single;
    expect(sub.name, '유튜브');
    expect(sub.iAmPayer, isTrue);
    expect(sub.shareOf.values, [7450, 7450]);
    expect(fake.asked, 1);
    expect(fake.scheduled, [sub.id]);
    expect(find.textContaining('유튜브'), findsOneWidget);

    await tester.tap(find.text('유튜브'));
    await tester.pumpAndSettle();
    expect(find.text('지수'), findsOneWidget);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(find.textContaining('7,450원 · 받음'), findsOneWidget);
    expect(find.textContaining('1명 중 1명 받음'), findsOneWidget);
    // 받음으로 표시하면 알림을 다시 예약한다.
    expect(fake.scheduled, [sub.id, sub.id]);
    await tester.tap(find.text('요청 글 복사'));
    await tester.pumpAndSettle();
    expect(copied.single, matches(RegExp(r'- 지수 7,450원 \(\d+일, 보냄\)')));
    await tester.tap(find.text('알림 미리 보기'));
    await tester.pumpAndSettle();
    expect(fake.shown, [sub.id]);

    // 지우면 알림도 지운다.
    await tester.tap(find.byTooltip('구독 지우기'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '확인'));
    await tester.pumpAndSettle();
    expect(fake.cancelled, [sub.id]);
    expect(await SubscriptionStore().list(), isEmpty);
  });

  testWidgets('금액을 직접 정하면 합이 맞아야 저장된다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final original = reminders;
    reminders = FakeReminders();
    addTearDown(() => reminders = original);
    await tester.pumpWidget(const MaterialApp(home: SubscriptionEditPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '구독 이름'), '멜론');
    await tester.enterText(
      find.widgetWithText(TextField, '한 달 금액 (원)'),
      '10000',
    );
    await tester.enterText(find.widgetWithText(TextField, '이름 2'), '지수');
    await tester.tap(find.text('사람마다 금액 직접 정하기'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '금액').at(0), '3000');
    await tester.enterText(find.widgetWithText(TextField, '금액').at(1), '6000');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('합(9,000원)이 한 달 금액(10,000원)과 달라요'),
      findsOneWidget,
    );
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '금액').at(1), '7000');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect((await SubscriptionStore().list()).single.shareOf.values, [
      3000,
      7000,
    ]);
  });

  testWidgets('나눠 내는 사람은 결제하는 사람 계좌로 송금하기를 쓴다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await SubscriptionStore().save(
      netflix(
        me: 'm2',
        account: const BankAccount(
          bank: 'kakao',
          number: '3333-01-1234567',
          holder: '김민수',
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SubscriptionDetailPage(id: 's1', now: DateTime(2026, 11, 30, 22)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('11월 정산'), findsOneWidget);
    expect(find.text('지수 (나)'), findsOneWidget);
    expect(find.text('5,666원 송금하기'), findsOneWidget);
    await tester.tap(find.text('5,666원 송금하기'));
    await tester.pumpAndSettle();
    expect(find.text('민수 님에게 보내기'), findsOneWidget);
    expect(find.text('5,666원'), findsWidgets);
  });

  testWidgets('함께 쓰는 마지막 달을 정하면 저장된다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final original = reminders;
    reminders = FakeReminders();
    addTearDown(() => reminders = original);
    await tester.pumpWidget(const MaterialApp(home: SubscriptionEditPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '구독 이름'), '멜론');
    await tester.enterText(
      find.widgetWithText(TextField, '한 달 금액 (원)'),
      '10000',
    );
    await tester.enterText(find.widgetWithText(TextField, '이름 2'), '지수');
    final now = DateTime.now();
    expect(find.textContaining('처음부터 · 매달 ${now.day}일'), findsOneWidget);
    await tester.tap(find.byTooltip('이름 2 마지막 달'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('${now.month}월까지'));
    await tester.pumpAndSettle();
    expect(find.text('${now.month}월까지'), findsOneWidget);
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    final saved = (await SubscriptionStore().list()).single;
    expect(saved.members[1].until, monthKey(now));
    expect(saved.members[1].joinedAt, isNull);
  });
}
