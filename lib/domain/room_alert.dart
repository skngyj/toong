import 'models.dart';

/// 방 삭제 전 알림 하나.
class RoomAlert {
  const RoomAlert({
    required this.index,
    required this.at,
    required this.title,
    required this.body,
  });

  /// 방마다 0(3일 전), 1(하루 전).
  final int index;
  final DateTime at;
  final String title;
  final String body;
}

/// 삭제 몇 시간 전에 알릴지. 방마다 이 순서로 [RoomAlert.index]가 붙는다.
const roomAlertLeads = [Duration(days: 3), Duration(days: 1)];

/// 알림이 밤에 울리지 않게 9시~21시 사이로 옮긴다. 삭제 시각보다 늦어지지 않게
/// 이른 새벽은 같은 날 9시로, 밤은 같은 날 21시로 당긴다.
DateTime _daytime(DateTime at) {
  final t = at.toLocal();
  if (t.hour < 9) return DateTime(t.year, t.month, t.day, 9);
  if (t.hour >= 21) return DateTime(t.year, t.month, t.day, 21);
  return t;
}

String _left(Duration d) =>
    d.inHours >= 24 ? '${d.inDays}일 뒤' : '${d.inHours.clamp(1, 23)}시간 뒤';

/// 이 방이 지워지기 전에 띄울 알림들. 이미 지난 알림은 뺀다.
///
/// 완료된 방은 정산 기록이 기기에 남으므로 알리지 않는다.
List<RoomAlert> roomDeleteAlerts(Room room, DateTime now) {
  if (room.isCompleted) return const [];
  final expires = room.expiresAt;
  return [
    for (final (index, lead) in roomAlertLeads.indexed)
      if (_daytime(expires.subtract(lead)) case final at
          when at.isAfter(now) && at.isBefore(expires))
        RoomAlert(
          index: index,
          at: at,
          title: '「${room.name}」 방이 ${_left(expires.difference(at))} 삭제돼요',
          body: room.isFrozen
              ? '얼린 방도 마지막 입력 후 30일이 지나면 지워져요. 정산을 마치거나 방장이 녹이고 입력하면 다시 30일 보관돼요.'
              : '30일 동안 입력이 없으면 방이 지워져요. 지출을 넣거나 정산을 마치면 기록이 남아요.',
        ),
  ];
}

/// 방 알림 id. 구독 알림(작은 수)과 겹치지 않게 10억부터 쓴다.
int roomAlertId(String roomId, int index) {
  var hash = 0x811c9dc5;
  for (final unit in roomId.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return 1000000000 + (hash % 500000000) * 2 + index;
}

/// 알림 payload. 누르면 그 방을 연다.
String roomAlertPayload(String roomId) => 'room:$roomId';
