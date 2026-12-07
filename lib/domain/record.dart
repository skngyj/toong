import 'dart:convert';

import 'bank.dart';
import 'models.dart';
import 'settlement.dart';

String _won(int value) => value.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => ',',
);

String _two(int value) => value.toString().padLeft(2, '0');

String _stamp(DateTime time) {
  final t = time.toLocal();
  return '${t.year}-${_two(t.month)}-${_two(t.day)} '
      '${_two(t.hour)}:${_two(t.minute)}';
}

/// 완료된 방에서 있었던 모든 거래를 사람이 읽는 텍스트로 만든다.
///
/// 지출마다 결제자·항목·금액·부담자·잔돈 부담자, 개인별 결제액·부담액·순잔액,
/// 최종 송금(누가 누구에게 얼마)을 담는다. 정산이 계산되지 않는 방이면 예외를 던진다.
String buildRecordText(Room room) {
  final settlement = calculateSettlement(room);
  final completedAt = room.completedAt ?? room.lastActivityAt;
  final lines = <String>[
    '[퉁 정산 기록] ${room.name} (방 코드 ${room.code})',
    '정산 완료: ${_stamp(completedAt)} · 방장 ${room.memberName(room.ownerMemberId)}',
    '참여자: ${room.members.map((m) => m.name).join(', ')}',
    '총액: ${_won(room.total)}원',
    '',
  ];
  for (final (index, expense) in room.expenses.indexed) {
    lines.add(
      '${index + 1}. ${expense.title} · 결제 ${room.memberName(expense.payerId)} · '
      '${_won(expense.total)}원',
    );
    for (final item in expense.items) {
      final each = item.amount ~/ item.memberIds.length;
      final names = item.memberIds.map(room.memberName).join(', ');
      final share = item.memberIds.length == 1
          ? names
          : '$names (각 ${_won(each)}원)';
      final remainder = item.remainder > 0
          ? ' · 잔돈 ${_won(item.remainder)}원 '
                '${room.memberName(item.remainderMemberId!)} 부담'
                '${item.remainderGoldenBell ? ' (잔돈 골든벨)' : ''}'
                '${item.remainderOdds == null ? '' : ' (확률 직접 정한 추첨: ${oddsLabel(room, item.remainderOdds!)})'}'
          : '';
      lines.add('   - ${item.name} ${_won(item.amount)}원 · $share$remainder');
    }
  }
  final bell = room.goldenBell;
  if (bell != null) {
    lines.add(
      '잔돈 골든벨: ${room.memberName(bell.memberId)} 님이 잔돈 ${_won(bell.total)}원을 냄',
    );
  }
  lines
    ..add('')
    ..add('개인별 정산');
  for (final member in room.members) {
    final balance = settlement.balance[member.id]!;
    final sign = balance > 0 ? '+' : '';
    lines.add(
      '- ${member.name}: 결제 ${_won(settlement.paid[member.id]!)}원 · '
      '부담 ${_won(settlement.owed[member.id]!)}원 · '
      '$sign${_won(balance)}원',
    );
  }
  lines
    ..add('')
    ..add('최종 송금');
  if (settlement.transfers.isEmpty) {
    lines.add('- 주고받을 돈이 없습니다.');
  }
  for (final transfer in settlement.transfers) {
    final paid = room.isPaid(transfer.from, transfer.to, transfer.amount)
        ? ' (송금 완료)'
        : '';
    lines.add(
      '- ${room.memberName(transfer.from)} → ${room.memberName(transfer.to)} '
      '${_won(transfer.amount)}원$paid',
    );
  }
  return lines.join('\n');
}

/// 기기에 보관하는 완료된 정산 기록. 서버 방이 삭제된 뒤에도 남는다.
class SettlementRecord {
  const SettlementRecord({
    required this.roomId,
    required this.name,
    required this.completedAt,
    required this.text,
    this.room,
  });
  final String roomId;
  final String name;
  final DateTime completedAt;
  final String text;

  /// 완료된 방 전체. 영수증 화면을 그릴 때 쓴다. 이 필드가 생기기 전에 저장된 기록은 null이고
  /// 그때는 [text]로 영수증을 그린다.
  final Room? room;

  factory SettlementRecord.fromRoom(Room room) => SettlementRecord(
    roomId: room.id,
    name: room.name,
    completedAt: room.completedAt!,
    text: buildRecordText(room),
    room: room,
  );

  Map<String, dynamic> toJson() => {
    'room_id': roomId,
    'name': name,
    'completed_at': completedAt.toUtc().toIso8601String(),
    'text': text,
    if (room != null) 'room': room!.toJson(),
  };
  factory SettlementRecord.fromJson(Map<String, dynamic> json) =>
      SettlementRecord(
        roomId: json['room_id'] as String,
        name: json['name'] as String,
        completedAt: DateTime.parse(json['completed_at'] as String).toUtc(),
        text: json['text'] as String,
        room: json['room'] is Map
            ? Room.fromJson(Map<String, dynamic>.from(json['room'] as Map))
            : null,
      );
  static SettlementRecord decode(String source) =>
      SettlementRecord.fromJson(jsonDecode(source) as Map<String, dynamic>);
  String encode() => jsonEncode(toJson());
}

/// 정산 완료 전에 단톡방에 보내는 송금 안내 글.
///
/// 누가 누구에게 얼마를 보내면 되는지, 받는 사람이 계좌를 등록했으면 그 계좌도 적는다.
/// 이미 보낸 송금에는 "(보냄)"을 붙인다. 정산이 계산되지 않는 방이면 예외를 던진다.
String buildTransferText(Room room) {
  final transfers = calculateSettlement(room).transfers;
  final lines = <String>['[퉁] ${room.name} 송금 안내'];
  if (transfers.isEmpty) {
    lines.add('주고받을 돈이 없어요.');
    return lines.join('\n');
  }
  for (final t in transfers) {
    final paid = room.isPaid(t.from, t.to, t.amount) ? ' (보냄)' : '';
    lines.add(
      '${room.memberName(t.from)} → ${room.memberName(t.to)} '
      '${_won(t.amount)}원$paid',
    );
  }
  final receivers = {for (final t in transfers) t.to};
  final accountLines = [
    for (final id in receivers)
      if (room.accounts[id] case final account?)
        '${room.memberName(id)}: ${bankName(account.bank)} ${account.number} '
            '(${account.holder})',
  ];
  if (accountLines.isNotEmpty) {
    lines
      ..add('')
      ..add('받는 계좌')
      ..addAll(accountLines);
  }
  return lines.join('\n');
}
