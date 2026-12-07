import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/bank.dart';
import '../domain/models.dart';
import '../domain/settlement.dart';
import 'receipt_scanner.dart';

String newId() {
  final random = Random.secure();
  return List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join();
}

abstract class RoomStore {
  bool get isCloud;

  /// 영수증 인식. 서버가 연결된 경우에만 있고, 체험 모드에서는 null이다.
  ReceiptScanner? get receiptScanner;
  Future<String> actorId();
  Future<List<Room>> listRooms();
  Future<Room> createRoom(String name, String nickname);

  /// 방 코드로 입장한다. [claim]이 true면 새 사람을 만들지 않고, 방장이 앱 없이 추가한
  /// 같은 이름의 참여자(미연결) 자리를 이어받는다. 지출·송금 표시·계좌가 그대로 이어진다.
  Future<Room> joinRoom(String code, String nickname, {bool claim = false});

  /// 입장 전에 [nickname]과 같은 이름의 미연결 참여자가 있는지 본다.
  Future<bool> canClaim(String code, String nickname);

  /// 참여자가 방을 나간다. 방장은 나갈 수 없다. 지출이나 잔돈에 들어간 사람은
  /// 정산이 깨지지 않게 미연결로 남고, 아니면 참여자 목록에서 빠진다.
  Future<void> leaveRoom(Room room);
  Future<Room> getRoom(String id);
  Future<Room> saveRoom(Room room);
  Future<Room> cloneRoom(Room source);
  Future<Room> linkMember(Room room, String historicalId, String joinedId);

  /// 방을 얼린다. 녹일 때까지 누구도 지출을 넣거나 고칠 수 없다. 방장만.
  Future<Room> freezeRoom(Room room);

  /// 얼린 방을 녹인다. 다시 입력할 수 있다.
  Future<Room> thawRoom(Room room);

  /// 정산을 완료한다. 방은 [roomCompletedLimit] 뒤 삭제된다.
  Future<Room> completeRoom(Room room);

  /// 방을 바로 삭제한다. 방장만 할 수 있다.
  Future<void> deleteRoom(Room room);

  /// 방장이 정산할 사람을 이름으로 추가한다. 앱 계정과 연결되지 않은 참여자로 들어간다.
  Future<Room> addMember(Room room, String name);

  /// 방장이 참여자를 뺀다. 방장과 지출에 들어간 사람은 뺄 수 없다.
  Future<Room> removeMember(Room room, String memberId);

  /// 송금 완료를 표시하거나([paid]가 true) 푼다. 보내는 사람, 받는 사람, 방장만 할 수 있고
  /// 얼린 방·완료된 방에서도 된다. 마지막 입력 시각은 바꾸지 않는다.
  Future<Room> markTransfer(Room room, Transfer transfer, {required bool paid});

  /// 참여자의 송금받을 계좌를 등록·수정한다. [account]가 null이면 지운다.
  /// 본인 계좌, 또는 방장이 앱 없이 추가한(미연결) 사람의 계좌만 바꿀 수 있다.
  Future<Room> setAccount(Room room, String memberId, BankAccount? account);

  /// 방장이 참여자 지출 추가를 허용하거나 막는다.
  Future<Room> setMemberExpenses(Room room, bool allowed);

  /// 지출 하나를 추가하거나 고친다. 방장은 모든 지출을, 허용된 방의 참여자는 새 지출과
  /// 자기가 추가한 지출을 다룬다. 추가한 사람(addedBy)은 저장소가 정한다.
  Future<Room> putExpense(Room room, Expense expense);

  /// 지출 하나를 지운다. 고치기와 같은 규칙(방장은 모두, 허용된 방의 참여자는 자기 것만)이고
  /// 얼린 방·완료된 방에서는 못 지운다. 지우는 것도 입력이라 30일 삭제 기한을 새로 센다.
  Future<Room> deleteExpense(Room room, String expenseId);

  /// 방장이 새 방 코드를 만든다. 지금부터 [roomCodeLimit] 동안 쓸 수 있고 이전 코드는 바로 막힌다.
  Future<Room> renewCode(Room room);
}

/// 한 방에 있을 수 있는 최대 인원.
const roomMemberLimit = 30;

/// 체험 모드 저장소. 서버와 같은 48시간 규칙을 기기 안에서 적용한다.
///
/// 기한이 지난 방은 즉시 입장·수정·복제를 막고, 방 목록을 불러올 때 실제로 지운다.
class LocalRoomStore implements RoomStore {
  LocalRoomStore({DateTime Function()? clock, this.receiptScanner})
    : _clock = clock ?? DateTime.now;
  final DateTime Function() _clock;

  /// 체험 모드에는 서버가 없어 기본값은 null이다. 테스트에서만 넣는다.
  @override
  final ReceiptScanner? receiptScanner;

  DateTime get _now => _clock().toUtc();

  @override
  bool get isCloud => false;

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  Room _live(Room room) {
    if (room.isExpiredAt(_now)) throw StateError(roomExpiredMessage);
    return room;
  }

  /// 입력을 받을 수 있는 방인지 확인한다. 얼린 방과 완료된 방은 입력을 막는다.
  Room _editable(Room room) {
    _live(room);
    if (room.isCompleted) throw StateError(roomCompletedMessage);
    if (room.isFrozen) throw StateError(roomFrozenMessage);
    return room;
  }

  /// 방장이 [change]로 방 상태를 바꾼다. 연장·얼리기·녹이기·완료가 함께 쓴다.
  Future<Room> _ownerUpdate(
    Room room,
    Room Function(Room current, List<Room> all, String actor) change,
  ) async {
    final rooms = await _all();
    final index = rooms.indexWhere((r) => r.id == room.id);
    if (index < 0) throw StateError(roomMissingMessage);
    final actor = await actorId();
    final current = _live(rooms[index]);
    if (!current.owns(actor)) throw StateError('방장만 할 수 있어요.');
    final updated = change(
      current,
      rooms,
      actor,
    ).copyWith(version: current.version + 1);
    rooms[index] = updated;
    await _write(rooms);
    return updated;
  }

  @override
  Future<Room> freezeRoom(Room room) => _ownerUpdate(room, (current, _, _) {
    _editable(current);
    return current.copyWith(frozenAt: _now, lastActivityAt: _now);
  });

  @override
  Future<Room> thawRoom(Room room) => _ownerUpdate(room, (current, _, _) {
    if (!current.isFrozen) throw StateError('얼린 방이 아니에요.');
    return current.copyWith(clearFrozen: true, lastActivityAt: _now);
  });

  @override
  Future<Room> completeRoom(Room room) => _ownerUpdate(room, (current, _, _) {
    _editable(current);
    if (current.expenses.isEmpty) {
      throw StateError('지출이 없는 방은 정산을 완료할 수 없어요.');
    }
    if (current.pendingRemainder > 0) {
      throw StateError('남은 잔돈의 부담자를 먼저 정해주세요.');
    }
    return current.copyWith(completedAt: _now);
  });

  @override
  Future<Room> markTransfer(
    Room room,
    Transfer transfer, {
    required bool paid,
  }) async {
    final rooms = await _all();
    final index = rooms.indexWhere((r) => r.id == room.id);
    if (index < 0) throw StateError(roomMissingMessage);
    final current = _live(rooms[index]);
    final actor = await actorId();
    final me = current.actorMember(actor);
    if (me == null) throw StateError('참여 중인 방만 표시할 수 있어요.');
    if (me.id != transfer.from &&
        me.id != transfer.to &&
        !current.owns(actor)) {
      throw StateError('보내는 사람, 받는 사람, 방장만 표시할 수 있어요.');
    }
    final marks = current.paidTransfers
        .where((m) => !(m.from == transfer.from && m.to == transfer.to))
        .toList();
    if (paid) {
      marks.add(
        PaidTransfer(
          from: transfer.from,
          to: transfer.to,
          amount: transfer.amount,
          by: me.id,
          at: _now,
        ),
      );
    }
    final updated = current.copyWith(
      paidTransfers: marks,
      version: current.version + 1,
    );
    rooms[index] = updated;
    await _write(rooms);
    return updated;
  }

  @override
  Future<Room> setAccount(
    Room room,
    String memberId,
    BankAccount? account,
  ) async {
    final rooms = await _all();
    final index = rooms.indexWhere((r) => r.id == room.id);
    if (index < 0) throw StateError(roomMissingMessage);
    final current = _live(rooms[index]);
    final actor = await actorId();
    final me = current.actorMember(actor);
    if (me == null) throw StateError('참여 중인 방만 계좌를 등록할 수 있어요.');
    final target = current.members.where((m) => m.id == memberId).firstOrNull;
    if (target == null) throw StateError('방에 없는 참여자예요.');
    if (me.id != memberId && !(current.owns(actor) && target.actorId == null)) {
      throw StateError('본인 계좌만 등록할 수 있어요. 앱 없이 추가한 사람은 방장이 넣을 수 있어요.');
    }
    final accounts = {...current.accounts};
    if (account == null) {
      accounts.remove(memberId);
    } else {
      final holder = account.holder.trim();
      if (!banks.any((b) => b.code == account.bank) ||
          !isValidAccountNumber(account.number) ||
          holder.isEmpty ||
          holder.length > 20) {
        throw StateError('은행, 계좌번호(숫자 8~20자리), 예금주(20자 이내)를 확인해주세요.');
      }
      accounts[memberId] = BankAccount(
        bank: account.bank,
        number: account.number.trim(),
        holder: holder,
      );
    }
    final updated = current.copyWith(
      accounts: accounts,
      version: current.version + 1,
    );
    rooms[index] = updated;
    await _write(rooms);
    return updated;
  }

  @override
  Future<Room> addMember(Room room, String name) =>
      _ownerUpdate(room, (current, _, _) {
        _editable(current);
        final clean = name.trim();
        if (clean.isEmpty || clean.length > 12) {
          throw StateError('이름은 1~12자로 입력해주세요.');
        }
        if (current.members.length >= roomMemberLimit) {
          throw StateError('한 방에는 $roomMemberLimit명까지 있을 수 있어요.');
        }
        if (current.members.any((m) => m.name == clean)) {
          throw StateError('이미 같은 이름의 참여자가 있어요.');
        }
        return current.copyWith(
          members: [
            ...current.members,
            Member(id: newId(), name: clean),
          ],
          lastActivityAt: _now,
        );
      });

  @override
  Future<Room> removeMember(Room room, String memberId) =>
      _ownerUpdate(room, (current, _, _) {
        _editable(current);
        if (memberId == current.ownerMemberId) {
          throw StateError('방장은 뺄 수 없어요.');
        }
        if (!current.members.any((m) => m.id == memberId)) {
          throw StateError('방에 없는 참여자예요.');
        }
        if (current.usesMember(memberId)) {
          throw StateError('지출에 들어간 사람은 뺄 수 없어요. 먼저 지출에서 빼주세요.');
        }
        return current.copyWith(
          members: current.members.where((m) => m.id != memberId).toList(),
          accounts: {...current.accounts}..remove(memberId),
          lastActivityAt: _now,
        );
      });

  @override
  Future<void> deleteRoom(Room room) async {
    final rooms = await _all();
    final current = rooms.where((r) => r.id == room.id).firstOrNull;
    if (current == null) return;
    if (!current.owns(await actorId())) {
      throw StateError('방장만 방을 삭제할 수 있어요.');
    }
    await _write(rooms.where((r) => r.id != room.id).toList());
  }

  @override
  Future<String> actorId() async {
    final prefs = await _prefs;
    var id = prefs.getString('toong_actor_id');
    if (id == null) {
      id = newId();
      await prefs.setString('toong_actor_id', id);
    }
    return id;
  }

  Future<List<Room>> _all() async {
    final prefs = await _prefs;
    final raw = prefs.getStringList('toong_rooms') ?? [];
    final now = _now;
    final rooms = raw
        .map((source) => Room.decode(source, fallbackActivity: now))
        .toList();
    // 마지막 입력 시각이 없던 이전 버전의 방은 지금부터 48시간을 센다.
    if (raw.any((source) => !source.contains('"last_activity_at"'))) {
      await _write(rooms);
    }
    return rooms;
  }

  /// 기한이 지난 방을 기기에서 지운다.
  Future<List<Room>> _purgeExpired() async {
    final rooms = await _all();
    final live = rooms.where((r) => !r.isExpiredAt(_now)).toList();
    if (live.length != rooms.length) await _write(live);
    return live;
  }

  Future<void> _write(List<Room> rooms) async {
    final prefs = await _prefs;
    await prefs.setStringList(
      'toong_rooms',
      rooms.map((r) => r.encode()).toList(),
    );
  }

  @override
  Future<List<Room>> listRooms() async {
    final actor = await actorId();
    return (await _purgeExpired())
        .where((r) => r.actorMember(actor) != null)
        .toList()
        .reversed
        .toList();
  }

  @override
  Future<Room> createRoom(String name, String nickname) async {
    final rooms = await _all();
    final actor = await actorId();
    final code = _newCode(rooms);
    final member = Member(id: newId(), name: nickname, actorId: actor);
    final room = Room(
      id: newId(),
      code: code,
      name: name,
      ownerMemberId: member.id,
      members: [member],
      expenses: [],
      version: 0,
      lastActivityAt: _now,
      codeExpiresAt: _now.add(roomCodeLimit),
    );
    await _write([...rooms, room]);
    return room;
  }

  /// 헷갈리는 글자(0·O·1·I)를 뺀 7자리 방 코드. 다른 방과 겹치지 않게 만든다.
  String _newCode(List<Room> rooms) {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = Random.secure();
    String code;
    do {
      code = List.generate(
        7,
        (_) => alphabet[random.nextInt(alphabet.length)],
      ).join();
    } while (rooms.any((r) => r.code == code));
    return code;
  }

  @override
  Future<Room> setMemberExpenses(Room room, bool allowed) =>
      _ownerUpdate(room, (current, _, _) {
        _editable(current);
        return current.copyWith(memberExpenses: allowed);
      });

  @override
  Future<Room> putExpense(Room room, Expense expense) async {
    final rooms = await _all();
    final index = rooms.indexWhere((r) => r.id == room.id);
    if (index < 0) throw StateError(roomMissingMessage);
    final current = _live(rooms[index]);
    _editable(current);
    final actor = await actorId();
    final me = current.actorMember(actor);
    if (me == null) throw StateError('참여 중인 방만 지출을 추가할 수 있어요.');
    if (!current.canAddExpense(actor)) {
      throw StateError('방장이 참여자 지출 추가를 허용하지 않았어요.');
    }
    final at = current.expenses.indexWhere((e) => e.id == expense.id);
    final prev = at < 0 ? null : current.expenses[at];
    if (prev != null && !current.canEditExpense(actor, prev)) {
      throw StateError('다른 사람이 추가한 지출은 고칠 수 없어요.');
    }
    final saved = Expense(
      id: expense.id,
      title: expense.title,
      payerId: expense.payerId,
      items: expense.items,
      addedBy: prev?.addedBy ?? me.id,
    );
    final expenses = [...current.expenses];
    at < 0 ? expenses.add(saved) : expenses[at] = saved;
    final updated = current.copyWith(
      expenses: expenses,
      version: current.version + 1,
      lastActivityAt: _now,
    );
    rooms[index] = updated;
    await _write(rooms);
    return updated;
  }

  @override
  Future<Room> deleteExpense(Room room, String expenseId) async {
    final rooms = await _all();
    final index = rooms.indexWhere((r) => r.id == room.id);
    if (index < 0) throw StateError(roomMissingMessage);
    final current = _live(rooms[index]);
    _editable(current);
    final actor = await actorId();
    if (current.actorMember(actor) == null) {
      throw StateError('참여 중인 방만 지출을 지울 수 있어요.');
    }
    final prev = current.expenses.where((e) => e.id == expenseId).firstOrNull;
    if (prev == null) throw StateError('이미 지워진 지출이에요.');
    if (!current.canEditExpense(actor, prev)) {
      throw StateError('다른 사람이 추가한 지출은 지울 수 없어요.');
    }
    final updated = current.copyWith(
      expenses: [
        for (final e in current.expenses)
          if (e.id != expenseId) e,
      ],
      version: current.version + 1,
      lastActivityAt: _now,
    );
    rooms[index] = updated;
    await _write(rooms);
    return updated;
  }

  @override
  Future<Room> renewCode(Room room) async {
    final rooms = await _all();
    final index = rooms.indexWhere((r) => r.id == room.id);
    if (index < 0) throw StateError(roomMissingMessage);
    final current = _live(rooms[index]);
    if (!current.owns(await actorId())) {
      throw StateError('방장만 새 방 코드를 만들 수 있어요.');
    }
    _editable(current);
    final updated = current.copyWith(
      code: _newCode(rooms),
      codeExpiresAt: _now.add(roomCodeLimit),
      version: current.version + 1,
    );
    rooms[index] = updated;
    await _write(rooms);
    return updated;
  }

  @override
  Future<Room> joinRoom(
    String code,
    String nickname, {
    bool claim = false,
  }) async {
    final rooms = await _all();
    final index = rooms.indexWhere((r) => r.code == code.trim().toUpperCase());
    if (index < 0) throw StateError('방 코드를 찾을 수 없습니다.');
    final actor = await actorId();
    final room = _live(rooms[index]);
    if (room.actorMember(actor) != null) return room;
    _editable(room);
    // 새로 들어오는 사람만 방 코드 만료를 확인한다.
    if (!room.codeActiveAt(_now)) throw StateError(roomCodeExpiredMessage);
    final target = claim ? room.claimable(nickname) : null;
    if (claim && target == null) throw StateError(noClaimMessage);
    final updated = room.copyWith(
      members: target == null
          ? [
              ...room.members,
              Member(id: newId(), name: nickname.trim(), actorId: actor),
            ]
          : [
              for (final m in room.members)
                m.id == target.id ? m.copyWith(actorId: actor) : m,
            ],
      version: room.version + 1,
      lastActivityAt: _now,
    );
    rooms[index] = updated;
    await _write(rooms);
    return updated;
  }

  @override
  Future<bool> canClaim(String code, String nickname) async {
    final room = (await _all())
        .where((r) => r.code == code.trim().toUpperCase())
        .firstOrNull;
    if (room == null) throw StateError('방 코드를 찾을 수 없습니다.');
    final live = _live(room);
    if (live.actorMember(await actorId()) != null) return false;
    _editable(live);
    if (!live.codeActiveAt(_now)) throw StateError(roomCodeExpiredMessage);
    return live.claimable(nickname) != null;
  }

  @override
  Future<void> leaveRoom(Room room) async {
    final rooms = await _all();
    final index = rooms.indexWhere((r) => r.id == room.id);
    if (index < 0) throw StateError('방을 찾을 수 없어요.');
    final current = rooms[index];
    final actor = await actorId();
    final me = current.actorMember(actor);
    if (me == null) throw StateError('참여 중인 방이 아니에요.');
    if (current.owns(actor)) throw StateError(ownerLeaveMessage);
    rooms[index] = current.usesMember(me.id)
        ? current.copyWith(
            members: [
              for (final m in current.members)
                m.id == me.id ? m.copyWith(clearActor: true) : m,
            ],
            version: current.version + 1,
          )
        : current.copyWith(
            members: current.members.where((m) => m.id != me.id).toList(),
            accounts: {...current.accounts}..remove(me.id),
            version: current.version + 1,
          );
    await _write(rooms);
  }

  @override
  Future<Room> getRoom(String id) async {
    final actor = await actorId();
    for (final room in await _all()) {
      if (room.id == id && room.actorMember(actor) != null) return _live(room);
    }
    throw StateError(roomMissingMessage);
  }

  @override
  Future<Room> saveRoom(Room room) async {
    final rooms = await _all();
    final index = rooms.indexWhere((r) => r.id == room.id);
    if (index < 0) throw StateError(roomMissingMessage);
    _editable(rooms[index]);
    if (!rooms[index].owns(await actorId())) {
      throw StateError('방장만 지출과 잔돈을 수정할 수 있습니다.');
    }
    if (rooms[index].version != room.version) {
      throw StateError('방 내용이 바뀌었습니다. 새로고침 후 다시 시도해주세요.');
    }
    if (jsonEncode(rooms[index].members.map((m) => m.toJson()).toList()) !=
        jsonEncode(room.members.map((m) => m.toJson()).toList())) {
      throw StateError('참여자 변경은 별도 절차로 진행해주세요.');
    }
    // 연장 횟수·얼림·완료 상태는 저장된 값을 따른다.
    final updated = rooms[index].copyWith(
      expenses: room.expenses,
      version: room.version + 1,
      lastActivityAt: _now,
    );
    rooms[index] = updated;
    await _write(rooms);
    return updated;
  }

  @override
  Future<Room> cloneRoom(Room source) async {
    final current = await getRoom(source.id);
    final actor = await actorId();
    final me = current.actorMember(actor);
    if (me == null) throw StateError('참여 중인 방만 복제할 수 있습니다.');
    final blank = await createRoom('${current.name} 복제', me.name);
    final cloned = Room(
      id: blank.id,
      code: blank.code,
      name: blank.name,
      ownerMemberId: me.id,
      members: current.members
          .map(
            (m) => m.copyWith(
              actorId: m.id == me.id ? actor : null,
              clearActor: m.id != me.id,
            ),
          )
          .toList(),
      expenses: current.expenses
          .map((e) => Expense.fromJson(e.toJson()))
          .toList(),
      version: blank.version,
      lastActivityAt: blank.lastActivityAt,
      sourceRoomId: current.id,
      codeExpiresAt: blank.codeExpiresAt,
    );
    final rooms = await _all();
    final index = rooms.indexWhere((r) => r.id == blank.id);
    rooms[index] = cloned;
    await _write(rooms);
    return cloned;
  }

  @override
  Future<Room> linkMember(
    Room room,
    String historicalId,
    String joinedId,
  ) async {
    final current = _editable(await getRoom(room.id));
    if (!current.owns(await actorId())) throw StateError('방장만 기록을 연결할 수 있습니다.');
    final old = current.members.where((m) => m.id == historicalId).firstOrNull;
    final fresh = current.members.where((m) => m.id == joinedId).firstOrNull;
    if (old == null ||
        fresh?.actorId == null ||
        old.actorId != null ||
        current.usesMember(joinedId)) {
      throw StateError('연결할 수 없는 참여자입니다.');
    }
    final updated = current.copyWith(
      members: current.members
          .where((m) => m.id != joinedId)
          .map(
            (m) =>
                m.id == historicalId ? m.copyWith(actorId: fresh!.actorId) : m,
          )
          .toList(),
    );
    final rooms = await _all();
    rooms[rooms.indexWhere((r) => r.id == room.id)] = updated.copyWith(
      version: current.version + 1,
      lastActivityAt: _now,
    );
    await _write(rooms);
    return rooms.firstWhere((r) => r.id == room.id);
  }
}

class CloudRoomStore implements RoomStore {
  CloudRoomStore(this.client) : receiptScanner = CloudReceiptScanner(client);
  final SupabaseClient client;
  @override
  bool get isCloud => true;
  @override
  final ReceiptScanner receiptScanner;

  Future<void> _signIn() async {
    if (client.auth.currentUser == null) {
      await client.auth.signInAnonymously();
    }
  }

  @override
  Future<String> actorId() async {
    await _signIn();
    return client.auth.currentUser!.id;
  }

  Room _room(dynamic value) =>
      Room.fromJson(Map<String, dynamic>.from(value as Map));

  @override
  Future<List<Room>> listRooms() async {
    await _signIn();
    final rows = await client
        .from('rooms')
        .select('data')
        .order('created_at', ascending: false);
    return rows.map((row) => _room(row['data'])).toList();
  }

  /// 방이 없는 익명 사용자는 서버에서 정리된다. 정리된 사용자의 세션으로
  /// 방을 만들거나 입장하면 서버가 [_staleSessionCode]로 거절하므로,
  /// 새 익명 사용자로 다시 로그인해 한 번 더 시도한다.
  Future<Room> _withFreshSession(Future<dynamic> Function() call) async {
    await _signIn();
    try {
      return _room(await call());
    } on PostgrestException catch (error) {
      if (error.code != _staleSessionCode) rethrow;
      await client.auth.signOut(scope: SignOutScope.local);
      await client.auth.signInAnonymously();
      return _room(await call());
    }
  }

  static const _staleSessionCode = 'TG401';

  @override
  Future<Room> createRoom(String name, String nickname) => _withFreshSession(
    () => client.rpc(
      'create_toong_room',
      params: {'p_name': name, 'p_nickname': nickname},
    ),
  );

  @override
  Future<Room> joinRoom(String code, String nickname, {bool claim = false}) =>
      _withFreshSession(
        () => client.rpc(
          claim ? 'claim_toong_member' : 'join_toong_room',
          params: {'p_code': code, 'p_nickname': nickname},
        ),
      );

  @override
  Future<bool> canClaim(String code, String nickname) async {
    Future<bool> peek() async =>
        await client.rpc(
          'peek_toong_claim',
          params: {'p_code': code, 'p_nickname': nickname},
        ) ==
        true;
    await _signIn();
    try {
      return await peek();
    } on PostgrestException catch (error) {
      if (error.code != _staleSessionCode) rethrow;
      await client.auth.signOut(scope: SignOutScope.local);
      await client.auth.signInAnonymously();
      return peek();
    }
  }

  @override
  Future<void> leaveRoom(Room room) async {
    await _signIn();
    await client.rpc('leave_toong_room', params: {'p_room_id': room.id});
  }

  Future<Room> _roomAction(String function, Room room) async {
    await _signIn();
    return _room(await client.rpc(function, params: {'p_room_id': room.id}));
  }

  @override
  Future<Room> freezeRoom(Room room) => _roomAction('freeze_toong_room', room);

  @override
  Future<Room> thawRoom(Room room) => _roomAction('thaw_toong_room', room);

  @override
  Future<Room> completeRoom(Room room) =>
      _roomAction('complete_toong_room', room);

  @override
  Future<Room> markTransfer(
    Room room,
    Transfer transfer, {
    required bool paid,
  }) async {
    await _signIn();
    return _room(
      await client.rpc(
        'mark_toong_transfer',
        params: {
          'p_room_id': room.id,
          'p_from': transfer.from,
          'p_to': transfer.to,
          'p_amount': transfer.amount,
          'p_paid': paid,
        },
      ),
    );
  }

  @override
  Future<Room> setAccount(
    Room room,
    String memberId,
    BankAccount? account,
  ) async {
    await _signIn();
    return _room(
      await client.rpc(
        'set_toong_account',
        params: {
          'p_room_id': room.id,
          'p_member_id': memberId,
          'p_bank': account?.bank,
          'p_number': account?.number.trim(),
          'p_holder': account?.holder.trim(),
        },
      ),
    );
  }

  @override
  Future<Room> setMemberExpenses(Room room, bool allowed) async {
    await _signIn();
    return _room(
      await client.rpc(
        'set_toong_member_expenses',
        params: {'p_room_id': room.id, 'p_allowed': allowed},
      ),
    );
  }

  @override
  Future<Room> putExpense(Room room, Expense expense) async {
    await _signIn();
    return _room(
      await client.rpc(
        'put_toong_expense',
        params: {'p_room_id': room.id, 'p_expense': expense.toJson()},
      ),
    );
  }

  @override
  Future<Room> deleteExpense(Room room, String expenseId) async {
    await _signIn();
    return _room(
      await client.rpc(
        'delete_toong_expense',
        params: {'p_room_id': room.id, 'p_expense_id': expenseId},
      ),
    );
  }

  @override
  Future<Room> renewCode(Room room) async {
    await _signIn();
    return _room(
      await client.rpc('renew_toong_code', params: {'p_room_id': room.id}),
    );
  }

  @override
  Future<Room> addMember(Room room, String name) async {
    await _signIn();
    return _room(
      await client.rpc(
        'add_toong_member',
        params: {'p_room_id': room.id, 'p_name': name},
      ),
    );
  }

  @override
  Future<Room> removeMember(Room room, String memberId) async {
    await _signIn();
    return _room(
      await client.rpc(
        'remove_toong_member',
        params: {'p_room_id': room.id, 'p_member_id': memberId},
      ),
    );
  }

  @override
  Future<void> deleteRoom(Room room) async {
    await _signIn();
    await client.rpc('delete_toong_room', params: {'p_room_id': room.id});
  }

  @override
  Future<Room> getRoom(String id) async {
    await _signIn();
    // 기한이 지난 방은 서버 정책에서 보이지 않는다.
    final row = await client
        .from('rooms')
        .select('data')
        .eq('id', id)
        .maybeSingle();
    if (row == null) throw StateError(roomMissingMessage);
    return _room(row['data']);
  }

  @override
  Future<Room> saveRoom(Room room) async {
    await _signIn();
    return _room(
      await client.rpc(
        'save_toong_room',
        params: {
          'p_room_id': room.id,
          'p_version': room.version,
          'p_data': room.toJson(),
        },
      ),
    );
  }

  @override
  Future<Room> cloneRoom(Room room) async {
    await _signIn();
    return _room(
      await client.rpc('clone_toong_room', params: {'p_room_id': room.id}),
    );
  }

  @override
  Future<Room> linkMember(
    Room room,
    String historicalId,
    String joinedId,
  ) async {
    await _signIn();
    return _room(
      await client.rpc(
        'link_toong_member',
        params: {
          'p_room_id': room.id,
          'p_historical_id': historicalId,
          'p_joined_id': joinedId,
        },
      ),
    );
  }
}
