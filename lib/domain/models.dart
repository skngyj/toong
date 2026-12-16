import 'dart:convert';

import 'bank.dart';
import 'draw.dart';

/// 정산을 완료하지 않은 방은 마지막 입력 후 이 기간 동안 입력이 없으면 삭제된다.
/// 얼리고 녹이는 것도 입력으로 친다.
const roomInactiveLimit = Duration(days: 30);

/// 정산을 완료한 방은 이 시간이 지나면 삭제된다. 기록은 각자 기기에 남는다.
const roomCompletedLimit = Duration(hours: 12);

const roomFrozenMessage = '얼린 방입니다. 방장이 녹인 뒤에 입력할 수 있어요.';
const roomCompletedMessage = '정산이 완료된 방입니다. 고치려면 정산을 복제해주세요.';
const roomExpiredMessage = '30일 동안 입력이 없어 삭제된 방입니다.';
const roomMissingMessage = '방을 찾을 수 없어요. 30일 동안 입력이 없어 삭제되었을 수 있습니다.';
const roomExpiryNotice = '정산을 완료하지 않고 30일 동안 입력이 없으면 방이 삭제됩니다.';

/// 방 코드(와 방 링크·QR)는 만든 뒤 이 시간 동안만 새 참여자가 쓸 수 있다.
/// 방장이 새 코드를 만들면 다시 시작되고 이전 코드는 바로 쓸 수 없다.
const roomCodeLimit = Duration(hours: 1);
const roomCodeExpiredMessage = '만료된 방 코드예요. 방장에게 새 코드를 받아주세요.';
const noClaimMessage = '이어받을 참여자가 없어요. 새로 입장해주세요.';
const ownerLeaveMessage = '방장은 나갈 수 없어요. 방을 삭제해주세요.';

/// 방 코드가 만료되기까지 남은 시간을 "48분 남음", "곧 만료", "만료됨"으로 보여준다.
String codeRemainingLabel(Duration left) {
  if (left <= Duration.zero) return '만료됨';
  if (left < const Duration(minutes: 1)) return '곧 만료';
  return '${left.inMinutes}분 남음';
}

/// 앱 미설치 친구도 열 수 있는 방 초대 웹 페이지(GitHub Pages, 저장소의 `site/`).
const webBase = 'https://skngyj.github.io/toong/';

/// 초대 페이지에 연결한 사용자 도메인. [webBase]는 이 주소로 넘어가므로, 이 주소의 링크·QR도 받는다.
const customWebHost = 'toong.kro.kr';

/// 카톡 등으로 보내는 방 링크. 웹 페이지가 열리고, 앱이 있으면 `퉁 앱에서 열기`로
/// 앱([appLink])을 연다. 앱이 없으면 방 코드와 Android 앱 받기를 보여준다.
///
/// 웹 페이지에서는 `?c=`로 받는다. 앱 링크는 코드를 경로에 둔다(`?code=`는 Supabase
/// 로그인 콜백으로 오인된다).
String roomLink(String code) => '$webBase?c=$code';

/// 앱을 바로 여는 링크. 웹 페이지의 `퉁 앱에서 열기`가 이 주소로 앱을 연다.
String appLink(String code) => 'toong://join/$code';

/// 방 링크(웹 링크나 앱 링크)에서 방 코드를 꺼낸다. 방 링크가 아니면 null.
String? codeFromLink(Uri uri) {
  final String raw;
  if (uri.scheme == 'toong' && uri.host == 'join') {
    raw = uri.pathSegments.firstOrNull ?? '';
  } else if (uri.toString().startsWith(webBase) ||
      (uri.host == customWebHost && uri.path.replaceAll('/', '').isEmpty)) {
    raw = uri.queryParameters['c'] ?? '';
  } else {
    return null;
  }
  final code = raw.toUpperCase();
  return RegExp(r'^[A-Z0-9]{6,8}$').hasMatch(code) ? code : null;
}

/// 삭제까지 남은 시간을 "1일 3시간", "5시간 20분", "12분" 형태로 보여준다.
String formatRemaining(Duration remaining) {
  if (remaining <= Duration.zero) return '곧 삭제';
  final days = remaining.inDays;
  final hours = remaining.inHours % 24;
  final minutes = remaining.inMinutes % 60;
  if (days > 0) return hours > 0 ? '$days일 $hours시간' : '$days일';
  if (hours > 0) return minutes > 0 ? '$hours시간 $minutes분' : '$hours시간';
  return minutes > 0 ? '$minutes분' : '1분 미만';
}

class Member {
  const Member({required this.id, required this.name, this.actorId});
  final String id;
  final String name;
  final String? actorId;

  Member copyWith({String? name, String? actorId, bool clearActor = false}) =>
      Member(
        id: id,
        name: name ?? this.name,
        actorId: clearActor ? null : actorId ?? this.actorId,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'actor_id': actorId,
  };
  factory Member.fromJson(Map<String, dynamic> json) => Member(
    id: json['id'] as String,
    name: json['name'] as String,
    actorId: json['actor_id'] as String?,
  );
}

class LineItem {
  const LineItem({
    required this.id,
    required this.name,
    required this.amount,
    required this.memberIds,
    this.remainderMemberId,
    this.remainderOdds,
    this.remainderGoldenBell = false,
  });
  final String id;
  final String name;
  final int amount;
  final List<String> memberIds;
  final String? remainderMemberId;

  /// 확률을 직접 정해 잔돈을 추첨했을 때 후보별 비율. 같은 확률 추첨이나 직접 고른 경우는 null.
  /// 모두에게 같은 추첨 조건이 보이도록 방에 함께 저장한다.
  final Map<String, int>? remainderOdds;

  /// 잔돈 골든벨로 정해졌으면 true. 골든벨을 울린 사람은 먹지 않은 메뉴의 잔돈도 낸다.
  final bool remainderGoldenBell;

  /// 잔돈 부담자를 정한다. [odds]는 확률을 직접 정한 추첨일 때만 넘긴다.
  LineItem withRemainder(
    String memberId, {
    Map<String, int>? odds,
    bool goldenBell = false,
  }) => LineItem(
    id: id,
    name: name,
    amount: amount,
    memberIds: memberIds,
    remainderMemberId: memberId,
    remainderOdds: odds,
    remainderGoldenBell: goldenBell,
  );

  int get remainder => memberIds.isEmpty ? 0 : amount % memberIds.length;
  bool get needsRemainder => remainder > 0 && remainderMemberId == null;

  LineItem copyWith({
    String? name,
    int? amount,
    List<String>? memberIds,
    String? remainderMemberId,
    bool clearRemainder = false,
  }) => LineItem(
    id: id,
    name: name ?? this.name,
    amount: amount ?? this.amount,
    memberIds: memberIds ?? this.memberIds,
    remainderMemberId: clearRemainder
        ? null
        : remainderMemberId ?? this.remainderMemberId,
    remainderOdds: clearRemainder || remainderMemberId != null
        ? null
        : remainderOdds,
    remainderGoldenBell: clearRemainder || remainderMemberId != null
        ? false
        : remainderGoldenBell,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'amount': amount,
    'member_ids': memberIds,
    'remainder_member_id': remainderMemberId,
    if (remainderOdds != null) 'remainder_odds': remainderOdds,
    if (remainderGoldenBell) 'remainder_golden_bell': true,
  };
  factory LineItem.fromJson(Map<String, dynamic> json) => LineItem(
    id: json['id'] as String,
    name: json['name'] as String,
    amount: (json['amount'] as num).toInt(),
    memberIds: List<String>.from(json['member_ids'] as List),
    remainderMemberId: json['remainder_member_id'] as String?,
    remainderOdds: _odds(json['remainder_odds']),
    remainderGoldenBell: json['remainder_golden_bell'] == true,
  );

  /// 저장된 비율을 읽는다. 모양이 이상하면 없는 것으로 본다.
  static Map<String, int>? _odds(Object? raw) {
    if (raw is! Map) return null;
    final odds = <String, int>{};
    for (final MapEntry(:key, :value) in raw.entries) {
      if (key is! String || value is! num || value < 1) return null;
      odds[key] = value.toInt();
    }
    return odds.isEmpty ? null : odds;
  }
}

class Expense {
  const Expense({
    required this.id,
    required this.title,
    required this.payerId,
    required this.items,
    this.addedBy,
  });
  final String id;
  final String title;
  final String payerId;
  final List<LineItem> items;

  /// 이 지출을 추가한 참여자 id. 예전 지출은 null(방장이 추가한 것으로 본다).
  final String? addedBy;
  int get total => items.fold(0, (sum, item) => sum + item.amount);

  /// 항목만 바꾼 같은 지출.
  Expense withItems(List<LineItem> items) => Expense(
    id: id,
    title: title,
    payerId: payerId,
    items: items,
    addedBy: addedBy,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'payer_id': payerId,
    'items': items.map((item) => item.toJson()).toList(),
    if (addedBy != null) 'added_by': addedBy,
  };
  factory Expense.fromJson(Map<String, dynamic> json) => Expense(
    id: json['id'] as String,
    title: json['title'] as String,
    payerId: json['payer_id'] as String,
    items: (json['items'] as List)
        .map(
          (item) => LineItem.fromJson(Map<String, dynamic>.from(item as Map)),
        )
        .toList(),
    addedBy: json['added_by'] as String?,
  );
}

/// 송금 완료 표시. 보내는 사람·받는 사람(또는 방장)이 정산 결과의 송금마다 표시한다.
/// 금액까지 같아야 같은 송금으로 본다. 지출이 바뀌어 금액이 달라지면 다시 확인해야 한다.
class PaidTransfer {
  const PaidTransfer({
    required this.from,
    required this.to,
    required this.amount,
    required this.by,
    required this.at,
  });
  final String from;
  final String to;
  final int amount;

  /// 표시한 참여자 id.
  final String by;
  final DateTime at;

  Map<String, dynamic> toJson() => {
    'from': from,
    'to': to,
    'amount': amount,
    'by': by,
    'at': at.toUtc().toIso8601String(),
  };
  factory PaidTransfer.fromJson(Map<String, dynamic> json) => PaidTransfer(
    from: json['from'] as String,
    to: json['to'] as String,
    amount: (json['amount'] as num).toInt(),
    by: json['by'] as String,
    at: DateTime.parse(json['at'] as String).toUtc(),
  );
}

class Room {
  const Room({
    required this.id,
    required this.code,
    required this.name,
    required this.ownerMemberId,
    required this.members,
    required this.expenses,
    required this.version,
    required this.lastActivityAt,
    this.sourceRoomId,
    this.extendCount = 0,
    this.frozenAt,
    this.completedAt,
    this.paidTransfers = const [],
    this.accounts = const {},
    this.codeExpiresAt,
    this.memberExpenses = false,
  });
  final String id;
  final String code;
  final String name;
  final String ownerMemberId;
  final List<Member> members;
  final List<Expense> expenses;
  final int version;
  final String? sourceRoomId;

  /// 마지막 입력(생성·입장·저장·기록 연결) 시각. 조회만으로는 바뀌지 않는다.
  final DateTime lastActivityAt;

  /// 방장이 `방 연장`을 누른 횟수.
  final int extendCount;

  /// 방을 얼린 시각. 얼리지 않았으면 null.
  final DateTime? frozenAt;

  /// 정산을 완료한 시각. 완료하지 않았으면 null.
  final DateTime? completedAt;

  /// 송금 완료 표시들. 서버가 관리한다(앱의 저장으로는 바뀌지 않는다).
  final List<PaidTransfer> paidTransfers;

  /// 방장이 허용하면 참여자도 지출을 추가하고, 자기가 추가한 지출을 고칠 수 있다.
  final bool memberExpenses;

  /// [actorId]가 지출을 추가할 수 있으면 true(방장, 또는 허용된 방의 참여자).
  bool canAddExpense(String actorId) =>
      owns(actorId) || (memberExpenses && actorMember(actorId) != null);

  /// [actorId]가 [expense]를 고칠 수 있으면 true(방장, 또는 허용된 방에서 자기가 추가한 지출).
  bool canEditExpense(String actorId, Expense expense) =>
      owns(actorId) ||
      (memberExpenses &&
          expense.addedBy != null &&
          actorMember(actorId)?.id == expense.addedBy);

  /// 방 코드 만료 시각. 서버가 관리한다. 예전에 저장된 방은 null(만료된 것으로 본다).
  final DateTime? codeExpiresAt;

  /// [now]에 방 코드로 새 참여자가 들어올 수 있으면 true.
  bool codeActiveAt(DateTime now) =>
      codeExpiresAt != null && now.isBefore(codeExpiresAt!);

  /// [now]부터 방 코드 만료까지 남은 시간. 지났으면 0.
  Duration codeLeftAt(DateTime now) => codeExpiresAt == null
      ? Duration.zero
      : codeExpiresAt!.difference(now).isNegative
      ? Duration.zero
      : codeExpiresAt!.difference(now);

  /// 참여자별 송금받을 계좌(참여자 id → 계좌). 서버가 관리한다(앱의 저장으로는 바뀌지 않는다).
  final Map<String, BankAccount> accounts;

  /// [from]이 [to]에게 보내는 송금의 완료 표시. 없으면 null.
  PaidTransfer? paidMark(String from, String to) {
    for (final mark in paidTransfers) {
      if (mark.from == from && mark.to == to) return mark;
    }
    return null;
  }

  /// [from]이 [to]에게 [amount]원을 보낸 것으로 표시돼 있는지(금액까지 같아야 한다).
  bool isPaid(String from, String to, int amount) =>
      paidMark(from, to)?.amount == amount;

  bool get isFrozen => frozenAt != null;
  bool get isCompleted => completedAt != null;

  /// 방이 삭제되는 시각. 완료 12시간 뒤, 그 외에는 마지막 입력 30일 뒤(얼려도 같다).
  DateTime get expiresAt =>
      completedAt?.add(roomCompletedLimit) ??
      lastActivityAt.add(roomInactiveLimit);
  bool isExpiredAt(DateTime now) => !now.isBefore(expiresAt);
  Duration remainingAt(DateTime now) {
    final left = expiresAt.difference(now);
    return left.isNegative ? Duration.zero : left;
  }

  int get total => expenses.fold(0, (sum, expense) => sum + expense.total);
  int get pendingRemainder => expenses.fold(
    0,
    (sum, expense) =>
        sum +
        expense.items
            .where((item) => item.needsRemainder)
            .fold(0, (a, item) => a + item.remainder),
  );
  Member? actorMember(String actorId) {
    for (final member in members) {
      if (member.actorId == actorId) return member;
    }
    return null;
  }

  String memberName(String id) {
    for (final member in members) {
      if (member.id == id) return member.name;
    }
    return '알 수 없는 참여자';
  }

  bool owns(String actorId) => actorMember(actorId)?.id == ownerMemberId;

  /// 이 참여자가 지출의 결제자나 부담자로 들어가 있는지.
  /// 방장이 앱 없이 추가한(미연결) 참여자 중 이름이 [nickname]과 같은 첫 사람.
  Member? claimable(String nickname) => members
      .where((m) => m.actorId == null && m.name == nickname.trim())
      .firstOrNull;

  bool usesMember(String memberId) => expenses.any(
    (e) =>
        e.payerId == memberId ||
        e.items.any(
          (i) =>
              i.memberIds.contains(memberId) || i.remainderMemberId == memberId,
        ),
  );

  /// 잔돈이 생기는 항목들(지출 순서대로).
  List<({Expense expense, LineItem item})> get remainderItems => [
    for (final e in expenses)
      for (final i in e.items)
        if (i.remainder > 0) (expense: e, item: i),
  ];

  /// 잔돈 골든벨이 울렸으면 울린 사람과 그 사람이 내는 골든벨 잔돈의 합. 아니면 null.
  ({String memberId, int total})? get goldenBell {
    final bells = [
      for (final r in remainderItems)
        if (r.item.remainderGoldenBell && r.item.remainderMemberId != null)
          r.item,
    ];
    if (bells.isEmpty) return null;
    return (
      memberId: bells.first.remainderMemberId!,
      total: bells.fold(0, (s, i) => s + i.remainder),
    );
  }

  /// 잔돈이 2건 이상이고 모두 한 사람이 내게 됐으면 그 사람("잔돈의 황제"). 아니면 null.
  String? get remainderEmperor {
    final items = remainderItems;
    if (items.length < 2 ||
        items.any((r) => r.item.remainderMemberId == null)) {
      return null;
    }
    final who = items.map((r) => r.item.remainderMemberId).toSet();
    return who.length == 1 ? who.single : null;
  }

  Room copyWith({
    List<Member>? members,
    List<Expense>? expenses,
    int? version,
    DateTime? lastActivityAt,
    int? extendCount,
    DateTime? frozenAt,
    bool clearFrozen = false,
    DateTime? completedAt,
    List<PaidTransfer>? paidTransfers,
    Map<String, BankAccount>? accounts,
    String? code,
    DateTime? codeExpiresAt,
    bool? memberExpenses,
  }) => Room(
    id: id,
    code: code ?? this.code,
    name: name,
    ownerMemberId: ownerMemberId,
    members: members ?? this.members,
    expenses: expenses ?? this.expenses,
    version: version ?? this.version,
    lastActivityAt: lastActivityAt ?? this.lastActivityAt,
    sourceRoomId: sourceRoomId,
    extendCount: extendCount ?? this.extendCount,
    frozenAt: clearFrozen ? null : frozenAt ?? this.frozenAt,
    completedAt: completedAt ?? this.completedAt,
    paidTransfers: paidTransfers ?? this.paidTransfers,
    accounts: accounts ?? this.accounts,
    codeExpiresAt: codeExpiresAt ?? this.codeExpiresAt,
    memberExpenses: memberExpenses ?? this.memberExpenses,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'code': code,
    'name': name,
    'owner_member_id': ownerMemberId,
    'members': members.map((member) => member.toJson()).toList(),
    'expenses': expenses.map((expense) => expense.toJson()).toList(),
    'version': version,
    'source_room_id': sourceRoomId,
    'last_activity_at': lastActivityAt.toUtc().toIso8601String(),
    'extend_count': extendCount,
    'frozen_at': frozenAt?.toUtc().toIso8601String(),
    'completed_at': completedAt?.toUtc().toIso8601String(),
    'paid_transfers': paidTransfers.map((m) => m.toJson()).toList(),
    'accounts': {
      for (final MapEntry(:key, :value) in accounts.entries)
        key: value.toJson(),
    },
    'code_expires_at': codeExpiresAt?.toUtc().toIso8601String(),
    'member_expenses': memberExpenses,
  };

  /// [fallbackActivity]는 이 필드가 생기기 전에 저장된 방에 쓰인다.
  factory Room.fromJson(
    Map<String, dynamic> json, {
    DateTime? fallbackActivity,
  }) => Room(
    id: json['id'] as String,
    code: json['code'] as String,
    name: json['name'] as String,
    ownerMemberId: json['owner_member_id'] as String,
    members: (json['members'] as List)
        .map(
          (member) => Member.fromJson(Map<String, dynamic>.from(member as Map)),
        )
        .toList(),
    expenses: (json['expenses'] as List)
        .map(
          (expense) =>
              Expense.fromJson(Map<String, dynamic>.from(expense as Map)),
        )
        .toList(),
    version: (json['version'] as num).toInt(),
    lastActivityAt: json['last_activity_at'] is String
        ? DateTime.parse(json['last_activity_at'] as String).toUtc()
        : (fallbackActivity ?? DateTime.now()).toUtc(),
    sourceRoomId: json['source_room_id'] as String?,
    extendCount: (json['extend_count'] as num?)?.toInt() ?? 0,
    frozenAt: _time(json['frozen_at']),
    completedAt: _time(json['completed_at']),
    paidTransfers: [
      for (final mark in json['paid_transfers'] as List? ?? const [])
        PaidTransfer.fromJson(Map<String, dynamic>.from(mark as Map)),
    ],
    accounts: {
      if (json['accounts'] case final Map raw)
        for (final MapEntry(:key, :value) in raw.entries)
          if (key is String && BankAccount.fromJson(value) != null)
            key: BankAccount.fromJson(value)!,
    },
    codeExpiresAt: _time(json['code_expires_at']),
    memberExpenses: json['member_expenses'] == true,
  );
  static DateTime? _time(Object? value) =>
      value is String ? DateTime.parse(value).toUtc() : null;
  static Room decode(String source, {DateTime? fallbackActivity}) =>
      Room.fromJson(
        jsonDecode(source) as Map<String, dynamic>,
        fallbackActivity: fallbackActivity,
      );
  String encode() => jsonEncode(toJson());
}

/// 확률을 직접 정한 잔돈 추첨의 조건을 "민수 25% · 지수 75%"처럼 보여준다.
String oddsLabel(Room room, Map<String, int> odds) {
  final ids = odds.keys.toList();
  final slots = drawSlots([for (final id in ids) odds[id]!]);
  return [
    for (final (i, id) in ids.indexed)
      '${room.memberName(id)} ${slots.percents[i]}%',
    if (slots.redo > 0) '다시 ${slots.redo}%',
  ].join(' · ');
}
