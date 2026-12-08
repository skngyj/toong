import 'package:shared_preferences/shared_preferences.dart';

import '../domain/models.dart';
import '../domain/record.dart';

/// 완료된 정산 기록을 이 기기에만 저장한다. 서버에는 보내지 않는다.
class RecordStore {
  static const _key = 'toong_records';

  /// 사용자가 지운 기록의 방 id. 완료된 방은 서버에서 지워지기 전까지 목록을 열 때마다
  /// 다시 저장되므로, 지운 방은 다시 저장하지 않도록 기억해 둔다.
  static const _removedKey = 'toong_records_removed';
  static const _removedLimit = 200;

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  /// 최근에 완료한 기록부터 돌려준다.
  Future<List<SettlementRecord>> list() async {
    final prefs = await _prefs;
    return (prefs.getStringList(_key) ?? [])
        .map(SettlementRecord.decode)
        .toList()
      ..sort((a, b) => b.completedAt.compareTo(a.completedAt));
  }

  /// 완료된 방의 기록을 저장한다. 이미 저장한 방이나 완료되지 않은 방은 건너뛴다.
  Future<void> keep(Room room) async {
    if (!room.isCompleted) return;
    final prefs = await _prefs;
    if ((prefs.getStringList(_removedKey) ?? []).contains(room.id)) return;
    final raw = prefs.getStringList(_key) ?? [];
    if (raw.map(SettlementRecord.decode).any((r) => r.roomId == room.id)) {
      return;
    }
    await prefs.setStringList(_key, [
      ...raw,
      SettlementRecord.fromRoom(room).encode(),
    ]);
  }

  /// 이미 저장한 기록이 있으면 [room]의 최신 내용(예: 송금 완료 표시)으로 바꾼다.
  Future<void> replace(Room room) async {
    if (!room.isCompleted) return;
    final prefs = await _prefs;
    final raw = prefs.getStringList(_key) ?? [];
    final index = raw.indexWhere(
      (s) => SettlementRecord.decode(s).roomId == room.id,
    );
    if (index < 0) return;
    raw[index] = SettlementRecord.fromRoom(room).encode();
    await prefs.setStringList(_key, raw);
  }

  Future<void> remove(String roomId) async {
    final prefs = await _prefs;
    final raw = prefs.getStringList(_key) ?? [];
    await prefs.setStringList(
      _key,
      raw.where((s) => SettlementRecord.decode(s).roomId != roomId).toList(),
    );
    final removed = [
      ...(prefs.getStringList(_removedKey) ?? []).where((id) => id != roomId),
      roomId,
    ];
    await prefs.setStringList(
      _removedKey,
      removed.length > _removedLimit
          ? removed.sublist(removed.length - _removedLimit)
          : removed,
    );
  }
}
