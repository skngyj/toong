/// 정기 구독 정산. 한 사람이 매달 결제하고 함께 쓰는 사람들이 나눠 낸다.
/// 이 기기에만 저장하며, 결제일 알림도 이 기기에만 온다.
library;

import 'bank.dart';

class SubscriptionMember {
  const SubscriptionMember({
    required this.id,
    required this.name,
    this.joinedAt,
    this.until,
  });
  final String id;
  final String name;

  /// 합류한 날. 이 날 첫 달 몫을 받고, 그 뒤로 매달 같은 날 받는다.
  /// null이면 처음부터 함께 써서 구독 결제일에 받는다.
  final DateTime? joinedAt;

  /// 마지막으로 내는 달('2026-11'). null이면 계속 함께 쓴다.
  final String? until;

  SubscriptionMember copyWith({
    String? name,
    DateTime? joinedAt,
    bool fromStart = false,
    String? until,
    bool forever = false,
  }) => SubscriptionMember(
    id: id,
    name: name ?? this.name,
    joinedAt: fromStart ? null : joinedAt ?? this.joinedAt,
    until: forever ? null : until ?? this.until,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (joinedAt != null) 'joined_at': dateKey(joinedAt!),
    if (until != null) 'until': until,
  };
  factory SubscriptionMember.fromJson(Map<String, dynamic> json) =>
      SubscriptionMember(
        id: json['id'] as String,
        name: json['name'] as String,
        joinedAt: json['joined_at'] == null
            ? null
            : DateTime.parse(json['joined_at'] as String),
        until: json['until'] as String?,
      );
}

/// 한 사람이 한 달에 낼 돈과 그 날.
typedef Due = ({SubscriptionMember member, DateTime date, int amount});

class Subscription {
  const Subscription({
    required this.id,
    required this.name,
    required this.amount,
    required this.day,
    required this.hour,
    required this.minute,
    required this.members,
    required this.payerId,
    required this.meId,
    required this.createdAt,
    this.shares,
    this.remindBefore = false,
    this.payerAccount,
    this.paid = const {},
    this.ledgerMonths = const [],
    this.notifyBase = 0,
  });

  final String id;

  /// 예: 넷플릭스
  final String name;

  /// 한 달 결제 금액.
  final int amount;

  /// 매달 결제일(1~31). 그 날이 없는 달은 마지막 날.
  final int day;

  /// 알림 시각.
  final int hour;
  final int minute;

  /// 함께 쓰는 사람들(결제하는 사람과 나 포함).
  final List<SubscriptionMember> members;
  final String payerId;

  /// 이 기기 주인.
  final String meId;
  final DateTime createdAt;

  /// 사람마다 직접 정한 금액(합이 [amount]). null이면 똑같이 나눈다.
  final Map<String, int>? shares;

  /// 결제일 전날에도 알릴지.
  final bool remindBefore;

  /// 결제하는 사람의 계좌. 요청 글과 송금하기에 쓴다.
  final BankAccount? payerAccount;

  /// 달('2026-11')마다 돈을 낸 사람 id.
  final Map<String, List<String>> paid;

  /// 가계부에 내 몫을 이미 넣은 달. 사용자가 지운 기록이 다시 생기지 않게 한다.
  final List<String> ledgerMonths;

  /// 알림 id의 시작값. 구독마다 다르다.
  final int notifyBase;

  String memberName(String id) =>
      members.where((m) => m.id == id).firstOrNull?.name ?? '알 수 없음';

  bool get iAmPayer => meId == payerId;

  /// 모두 함께 쓸 때 사람마다 낼 금액. 똑같이 나누면 잔돈은 결제하는 사람이 낸다.
  Map<String, int> get shareOf => _split(members.map((m) => m.id).toSet());

  Map<String, int> _split(Set<String> active) {
    if (shares != null) {
      return {
        for (final m in members)
          m.id: active.contains(m.id) ? shares![m.id] ?? 0 : 0,
      };
    }
    final each = amount ~/ active.length;
    final left = amount - each * active.length;
    return {
      for (final m in members)
        m.id: active.contains(m.id) ? each + (m.id == payerId ? left : 0) : 0,
    };
  }

  int get myShare => shareOf[meId] ?? 0;

  /// 결제하는 사람에게 보낼 사람들(결제하는 사람 제외, 0원 제외).
  List<SubscriptionMember> get senders => [
    for (final m in members)
      if (m.id != payerId && (shareOf[m.id] ?? 0) > 0) m,
  ];

  /// 이 사람이 돈을 내기 시작하는 날. 결제하는 사람과 처음부터 함께한 사람은 등록한 날.
  DateTime startOf(SubscriptionMember m) {
    final at = m.id == payerId ? null : m.joinedAt;
    final from = at ?? createdAt;
    return DateTime(from.year, from.month, from.day);
  }

  /// 매달 내는 날. 결제하는 사람은 결제일, 중간에 합류한 사람은 합류한 날.
  int dayOf(SubscriptionMember m) =>
      m.id == payerId ? day : m.joinedAt?.day ?? day;

  /// [year]년 [month]월에 이 사람이 낼 날. 아직 합류 전이거나 빠진 뒤면 null.
  DateTime? dueDate(SubscriptionMember m, int year, int month) {
    final date = billingDate(year, month, dayOf(m));
    if (date.isBefore(startOf(m))) return null;
    if (m.id != payerId &&
        m.until != null &&
        monthKey(date).compareTo(m.until!) > 0) {
      return null;
    }
    return date;
  }

  /// [year]년 [month]월에 사람마다 낼 금액. 그 달에 함께 쓰는 사람끼리 나눈다.
  /// 결제하는 사람은 늘 함께 쓰는 것으로 본다.
  Map<String, int> shareIn(int year, int month) => _split({
    payerId,
    for (final m in members)
      if (dueDate(m, year, month) != null) m.id,
  });

  /// [year]년 [month]월에 결제하는 사람이 받을 돈. 날짜순.
  List<Due> duesIn(int year, int month) {
    final share = shareIn(year, month);
    return [
      for (final m in members)
        if (m.id != payerId && (share[m.id] ?? 0) > 0)
          if (dueDate(m, year, month) case final date?)
            (member: m, date: date, amount: share[m.id]!),
    ]..sort((a, b) => a.date.compareTo(b.date));
  }

  /// [now]까지 날짜가 지났는데 아직 내지 않은 돈. 최근 12달 안에서, 오래된 것부터.
  List<Due> overdue(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final result = <Due>[];
    for (var i = 12; i >= 0; i--) {
      final month = DateTime(now.year, now.month - i);
      final paid = paidIn(monthKey(month));
      for (final due in duesIn(month.year, month.month)) {
        if (due.date.isBefore(today) && !paid.contains(due.member.id)) {
          result.add(due);
        }
      }
    }
    return result;
  }

  /// [month]에 돈을 낸 사람 id. 결제하는 사람은 늘 낸 것으로 본다.
  Set<String> paidIn(String month) => {...?paid[month], payerId};

  Subscription copyWith({
    String? name,
    int? amount,
    int? day,
    int? hour,
    int? minute,
    List<SubscriptionMember>? members,
    String? payerId,
    Map<String, int>? shares,
    bool clearShares = false,
    bool? remindBefore,
    BankAccount? payerAccount,
    bool clearAccount = false,
    Map<String, List<String>>? paid,
    List<String>? ledgerMonths,
    int? notifyBase,
  }) => Subscription(
    id: id,
    name: name ?? this.name,
    amount: amount ?? this.amount,
    day: day ?? this.day,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    members: members ?? this.members,
    payerId: payerId ?? this.payerId,
    meId: meId,
    createdAt: createdAt,
    shares: clearShares ? null : shares ?? this.shares,
    remindBefore: remindBefore ?? this.remindBefore,
    payerAccount: clearAccount ? null : payerAccount ?? this.payerAccount,
    paid: paid ?? this.paid,
    ledgerMonths: ledgerMonths ?? this.ledgerMonths,
    notifyBase: notifyBase ?? this.notifyBase,
  );

  /// [month]에 [memberId]가 낸 것으로 표시하거나 푼다.
  Subscription markPaid(String month, String memberId, bool value) {
    final set = {...?paid[month]};
    value ? set.add(memberId) : set.remove(memberId);
    return copyWith(paid: {...paid, month: set.toList()..sort()});
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'amount': amount,
    'day': day,
    'hour': hour,
    'minute': minute,
    'members': members.map((m) => m.toJson()).toList(),
    'payer_id': payerId,
    'me_id': meId,
    'created_at': createdAt.toIso8601String(),
    'shares': shares,
    'remind_before': remindBefore,
    'payer_account': payerAccount?.toJson(),
    'paid': paid,
    'ledger_months': ledgerMonths,
    'notify_base': notifyBase,
  };

  factory Subscription.fromJson(Map<String, dynamic> json) => Subscription(
    id: json['id'] as String,
    name: json['name'] as String,
    amount: (json['amount'] as num).toInt(),
    day: (json['day'] as num).toInt(),
    hour: (json['hour'] as num).toInt(),
    minute: (json['minute'] as num).toInt(),
    members: [
      for (final m in json['members'] as List)
        SubscriptionMember.fromJson(Map<String, dynamic>.from(m as Map)),
    ],
    payerId: json['payer_id'] as String,
    meId: json['me_id'] as String,
    createdAt: DateTime.parse(json['created_at'] as String),
    shares: (json['shares'] as Map?)?.map(
      (k, v) => MapEntry(k as String, (v as num).toInt()),
    ),
    remindBefore: json['remind_before'] as bool? ?? false,
    payerAccount: BankAccount.fromJson(json['payer_account']),
    paid: {
      for (final MapEntry(:key, :value)
          in (json['paid'] as Map? ?? const {}).entries)
        key as String: List<String>.from(value as List),
    },
    ledgerMonths: List<String>.from(json['ledger_months'] as List? ?? const []),
    notifyBase: (json['notify_base'] as num?)?.toInt() ?? 0,
  );
}

/// '2026-11'처럼 달을 나타내는 글자.
String monthKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}';

/// '2026-11-03'처럼 날을 나타내는 글자.
String dateKey(DateTime date) =>
    '${monthKey(date)}-${date.day.toString().padLeft(2, '0')}';

/// [year]년 [month]월의 결제일. 그 날이 없는 달은 마지막 날이다.
DateTime billingDate(
  int year,
  int month,
  int day, {
  int hour = 0,
  int minute = 0,
}) {
  final last = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, day > last ? last : day, hour, minute);
}

/// [from] 뒤(같은 시각 포함하지 않음)로 다가오는 결제 알림 시각 [count]개.
List<DateTime> upcomingBillings(Subscription s, DateTime from, int count) {
  final result = <DateTime>[];
  var year = from.year, month = from.month;
  while (result.length < count) {
    final at = billingDate(year, month, s.day, hour: s.hour, minute: s.minute);
    if (at.isAfter(from)) result.add(at);
    month++;
    if (month > 12) {
      month = 1;
      year++;
    }
  }
  return result;
}

String _won(int v) =>
    '${v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}원';

String _names(List<Due> dues) => dues.map((d) => d.member.name).join('·');

String _amounts(List<Due> dues) {
  if (dues.length == 1) return _won(dues.single.amount);
  final amounts = dues.map((d) => d.amount).toSet();
  return amounts.length == 1
      ? '각 ${_won(amounts.single)}'
      : dues.map((d) => '${d.member.name} ${_won(d.amount)}').join(', ');
}

/// 결제일 알림 문구. [date]가 없으면 이번 달 기준이다.
({String title, String body}) billingMessage(Subscription s, [DateTime? date]) {
  final at =
      date ?? billingDate(DateTime.now().year, DateTime.now().month, s.day);
  if (s.iAmPayer) {
    final today = s
        .duesIn(at.year, at.month)
        .where((d) => _sameDay(d.date, at))
        .toList();
    return (
      title: '오늘은 ${s.name} 결제일이에요',
      body: today.isEmpty
          ? '이번 달 ${_won(s.amount)}이 결제돼요.'
          : '${_names(today)} 님에게 ${_amounts(today)} 받을 차례예요.',
    );
  }
  final share = s.shareIn(at.year, at.month)[s.meId] ?? s.myShare;
  return (
    title: '오늘은 ${s.name} 보낼 날이에요',
    body: '${_won(share)}을 ${s.memberName(s.payerId)} 님에게 보낼 날이에요.',
  );
}

/// 결제일(나눠 내는 사람은 내가 보낼 날) 전날 알림 문구.
({String title, String body}) reminderMessage(Subscription s) => s.iAmPayer
    ? (
        title: '내일은 ${s.name} 결제일이에요',
        body: '${_won(s.amount)}이 결제돼요. 함께 쓰는 사람들에게 미리 알려주세요.',
      )
    : (
        title: '내일은 ${s.name} 보낼 날이에요',
        body: '${_won(s.myShare)}을 ${s.memberName(s.payerId)} 님에게 보낼 준비를 해주세요.',
      );

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// 예약할 알림 하나.
typedef SubscriptionAlert = ({DateTime at, String title, String body});

/// [from] 뒤로 [months]달 동안 울릴 알림. 시각순.
/// - 결제하는 사람: 결제일, 결제일과 다른 날 받을 사람이 있는 날, 받을 날 다음 날까지 받지
///   못했으면 한 번 더(받음 표시를 하면 다시 예약할 때 빠진다), 전날 알림(선택).
/// - 나눠 내는 사람: 내가 보낼 날, 그 전날(선택).
List<SubscriptionAlert> subscriptionAlerts(
  Subscription s,
  DateTime from, {
  int months = 12,
}) {
  final result = <SubscriptionAlert>[];
  DateTime at(DateTime d) => DateTime(d.year, d.month, d.day, s.hour, s.minute);
  void add(DateTime when, ({String title, String body}) m) {
    if (when.isAfter(from)) {
      result.add((at: when, title: m.title, body: m.body));
    }
  }

  for (var i = 0; i <= months; i++) {
    final month = DateTime(from.year, from.month + i);
    if (s.iAmPayer) {
      final bill = s.dueDate(
        s.members.firstWhere((m) => m.id == s.payerId),
        month.year,
        month.month,
      );
      if (bill != null) {
        add(at(bill), billingMessage(s, bill));
        if (s.remindBefore) {
          add(at(bill).subtract(const Duration(days: 1)), reminderMessage(s));
        }
      }
      final dues = s.duesIn(month.year, month.month);
      final paid = s.paidIn(monthKey(month));
      final byDay = <DateTime, List<Due>>{};
      final lateByDay = <DateTime, List<Due>>{};
      for (final d in dues) {
        if (bill == null || !_sameDay(d.date, bill)) {
          byDay.putIfAbsent(d.date, () => []).add(d);
        }
        if (!paid.contains(d.member.id)) {
          lateByDay
              .putIfAbsent(d.date.add(const Duration(days: 1)), () => [])
              .add(d);
        }
      }
      for (final MapEntry(key: day, value: list) in byDay.entries) {
        add(at(day), (
          title: '오늘은 ${s.name} 받을 날이에요',
          body: '${_names(list)} 님에게 ${_amounts(list)} 받을 차례예요.',
        ));
      }
      for (final MapEntry(key: day, value: list) in lateByDay.entries) {
        add(at(day), (
          title: '${s.name} 아직 못 받은 돈이 있어요',
          body:
              '${_names(list)} 님 ${_amounts(list)}을 어제 받기로 했어요. '
              '받았으면 앱에서 받음으로 표시해주세요.',
        ));
      }
    } else {
      final me = s.members.where((m) => m.id == s.meId).firstOrNull;
      final date = me == null ? null : s.dueDate(me, month.year, month.month);
      final share = s.shareIn(month.year, month.month)[s.meId] ?? 0;
      if (date != null && share > 0) {
        add(at(date), billingMessage(s, date));
        if (s.remindBefore) {
          add(at(date).subtract(const Duration(days: 1)), reminderMessage(s));
        }
      }
    }
  }
  result.sort((a, b) => a.at.compareTo(b.at));
  return result;
}

/// 친구에게 보낼 요청 글.
String requestText(Subscription s, DateTime month) {
  final paid = s.paidIn(monthKey(month));
  final lines = <String>[
    '[퉁] ${month.month}월 ${s.name} ${_won(s.amount)} 정산',
    for (final d in s.duesIn(month.year, month.month))
      '- ${d.member.name} ${_won(d.amount)} (${d.date.day}일'
          '${paid.contains(d.member.id) ? ', 보냄' : ''})',
    '${s.memberName(s.payerId)} 님에게 보내주세요.',
  ];
  if (s.payerAccount != null) lines.add(s.payerAccount!.label);
  return lines.join('\n');
}
