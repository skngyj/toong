import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'account_ui.dart';
import 'data/nickname_store.dart';
import 'data/room_store.dart' show newId;
import 'data/subscription_store.dart';
import 'domain/bank.dart';
import 'domain/subscription.dart';
import 'fun.dart';
import 'reminders.dart';
import 'reveal.dart';
import 'theme.dart';

String _won(int v) =>
    '${v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}원';

/// "오전 9:00", "오후 9:30"
String timeLabel(int hour, int minute) {
  final half = hour < 12 ? '오전' : '오후';
  final h = hour % 12 == 0 ? 12 : hour % 12;
  return '$half $h:${minute.toString().padLeft(2, '0')}';
}

/// 정기 구독 목록.
class SubscriptionListPage extends StatefulWidget {
  const SubscriptionListPage({super.key});
  @override
  State<SubscriptionListPage> createState() => _SubscriptionListPageState();
}

class _SubscriptionListPageState extends State<SubscriptionListPage> {
  late Future<List<Subscription>> future = SubscriptionStore().list();

  void reload() => setState(() {
    future = SubscriptionStore().list();
  });

  Future<void> open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('정기 구독')),
    body: FutureBuilder(
      future: future,
      builder: (context, snapshot) {
        final items = snapshot.data;
        if (items == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final now = DateTime.now();
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            const Text(
              '넷플릭스처럼 한 사람이 결제하고 나눠 내는 구독을 등록하면, 결제일마다 '
              '누가 얼마를 보낼지 알려줘요. 이 기기에만 저장돼요.',
              style: TextStyle(color: toongSub),
            ),
            const SizedBox(height: 16),
            if (items.isEmpty)
              const EmptyState(
                message: '아직 등록한 구독이 없어요.',
                hint: '넷플릭스·유튜브처럼 나눠 내는 구독을 추가해 보세요.',
              ),
            for (final s in items)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(18, 8, 12, 8),
                  title: Text(
                    s.name,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    '매달 ${s.day}일 · ${_won(s.amount)} · ${s.members.length}명\n'
                    '${s.iAmPayer ? _payerSummary(s, now) : '내 몫 ${_won(s.shareIn(now.year, now.month)[s.meId] ?? 0)} → ${s.memberName(s.payerId)}'}',
                    style: s.iAmPayer && s.overdue(now).isNotEmpty
                        ? const TextStyle(color: toongDanger)
                        : null,
                  ),
                  isThreeLine: true,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(SubscriptionDetailPage(id: s.id)),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () => open(const SubscriptionEditPage()),
              icon: const Icon(Icons.add),
              label: const Text('구독 추가'),
            ),
          ],
        );
      },
    ),
  );
}

String _payerSummary(Subscription s, DateTime now) {
  final dues = s.duesIn(now.year, now.month);
  final paid = s.paidIn(monthKey(now));
  final late = s.overdue(now).length;
  return '내가 결제 · 이번 달 ${dues.where((d) => paid.contains(d.member.id)).length}'
      '/${dues.length}명 받음${late > 0 ? ' · 못 받은 돈 $late건' : ''}';
}

/// "3월 3일", 올해가 아니면 "2027년 3월 3일".
String _dateLabel(DateTime d, DateTime now) =>
    '${d.year == now.year ? '' : '${d.year}년 '}${d.month}월 ${d.day}일';

/// "5월", 올해가 아니면 "2027년 5월".
String _monthLabel(String key, DateTime now) {
  final [y, m] = key.split('-').map(int.parse).toList();
  return '${y == now.year ? '' : '$y년 '}$m월';
}

/// 구독 등록·수정.
class SubscriptionEditPage extends StatefulWidget {
  const SubscriptionEditPage({super.key, this.initial});
  final Subscription? initial;
  @override
  State<SubscriptionEditPage> createState() => _SubscriptionEditPageState();
}

class _MemberDraft {
  _MemberDraft(this.id, String name, int? share, {this.joinedAt, this.until})
    : name = TextEditingController(text: name),
      share = TextEditingController(text: share == null ? '' : '$share');
  final String id;
  final TextEditingController name;
  final TextEditingController share;

  /// 합류한 날. null이면 처음부터.
  DateTime? joinedAt;

  /// 마지막으로 내는 달. null이면 계속.
  String? until;
  void dispose() {
    name.dispose();
    share.dispose();
  }
}

class _SubscriptionEditPageState extends State<SubscriptionEditPage> {
  late final Subscription? s = widget.initial;
  late final name = TextEditingController(text: s?.name);
  late final amount = TextEditingController(
    text: s == null ? '' : '${s!.amount}',
  );
  late int day = s?.day ?? DateTime.now().day;
  late int hour = s?.hour ?? 10;
  late int minute = s?.minute ?? 0;
  late bool remindBefore = s?.remindBefore ?? false;
  late bool custom = s?.shares != null;
  late final List<_MemberDraft> members = s == null
      ? [_MemberDraft(newId(), '나', null), _MemberDraft(newId(), '', null)]
      : [
          for (final m in s!.members)
            _MemberDraft(
              m.id,
              m.name,
              s!.shares?[m.id],
              joinedAt: m.joinedAt,
              until: m.until,
            ),
        ];
  late String meId = s?.meId ?? members.first.id;
  late String payerId = s?.payerId ?? members.first.id;
  late final account = AccountController(s?.payerAccount);
  late final DateTime created = s?.createdAt ?? DateTime.now();
  bool busy = false;

  /// 이미 있는 구독에 사람을 더하면 오늘 합류한 것으로 시작한다.
  _MemberDraft newMember() {
    final now = DateTime.now();
    return _MemberDraft(
      newId(),
      '',
      null,
      joinedAt: s == null ? null : DateTime(now.year, now.month, now.day),
    );
  }

  Future<void> pickJoin(_MemberDraft m) async {
    final now = DateTime.now();
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.all_inclusive),
              title: const Text('처음부터 함께'),
              subtitle: Text('매달 $day일(결제일)에 받아요.'),
              onTap: () => Navigator.pop(context, 'start'),
            ),
            ListTile(
              leading: const Icon(Icons.event),
              title: const Text('합류한 날 고르기'),
              subtitle: const Text('그날 첫 달 몫을 받고, 매달 같은 날 받아요.'),
              onTap: () => Navigator.pop(context, 'pick'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'start') return setState(() => m.joinedAt = null);
    final picked = await showDatePicker(
      context: context,
      initialDate: m.joinedAt ?? DateTime(now.year, now.month, now.day),
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 2, 12, 31),
      helpText: '합류한 날',
    );
    if (picked != null && mounted) {
      setState(
        () => m.joinedAt = DateTime(picked.year, picked.month, picked.day),
      );
    }
  }

  Future<void> pickUntil(_MemberDraft m) async {
    final now = DateTime.now();
    final from = m.joinedAt ?? created;
    final first = DateTime(from.year, from.month);
    final latest = DateTime(now.year, now.month + 24);
    final months = [
      for (var d = first; !d.isAfter(latest); d = DateTime(d.year, d.month + 1))
        monthKey(d),
    ];
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  '몇 월까지 함께 쓰나요? 고른 달까지 내고, 다음 달부터 빠져요.',
                  style: TextStyle(color: toongSub),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.all_inclusive),
                title: const Text('계속 함께'),
                selected: m.until == null,
                onTap: () => Navigator.pop(context, ''),
              ),
              for (final key in months)
                ListTile(
                  title: Text('${_monthLabel(key, now)}까지'),
                  selected: m.until == key,
                  onTap: () => Navigator.pop(context, key),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() => m.until = picked.isEmpty ? null : picked);
    }
  }

  @override
  void initState() {
    super.initState();
    // 새 구독이면 저장된 닉네임과 내 계좌를 채운다.
    if (s == null) {
      NicknameStore().load().then((nick) {
        final me = members.first.name;
        if (nick != null && mounted && me.text == '나') {
          setState(() => me.text = nick);
        }
      });
      MyAccountStore().load().then((saved) {
        if (saved != null && mounted && account.isEmpty) {
          setState(() => account.fill(saved));
        }
      });
    }
  }

  @override
  void dispose() {
    name.dispose();
    amount.dispose();
    account.dispose();
    for (final m in members) {
      m.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    String? problem;
    TextEditingController? field;
    final total = int.tryParse(amount.text.trim());
    final names = [for (final m in members) m.name.text.trim()];
    Map<String, int>? shares;
    if (name.text.trim().isEmpty) {
      problem = '구독 이름을 입력해주세요.';
      field = name;
    } else if (total == null || total < 1 || total > 10000000) {
      problem = '한 달 금액을 1원 이상 입력해주세요.';
      field = amount;
    } else if (members.length < 2) {
      problem = '함께 쓰는 사람을 한 명 이상 추가해주세요.';
    } else if (names.any((n) => n.isEmpty || n.length > 12)) {
      problem = '이름을 1~12자로 입력해주세요.';
      field = members.firstWhere((m) {
        final n = m.name.text.trim();
        return n.isEmpty || n.length > 12;
      }).name;
    } else if (names.toSet().length != names.length) {
      problem = '같은 이름이 있어요.';
    } else if (members.any(
      (m) =>
          m.id != payerId &&
          m.until != null &&
          m.until!.compareTo(monthKey(m.joinedAt ?? created)) < 0,
    )) {
      problem = '함께 쓰는 마지막 달이 합류한 달보다 빨라요.';
    } else if (custom) {
      shares = {
        for (final m in members) m.id: int.tryParse(m.share.text.trim()) ?? -1,
      };
      final sum = shares.values.fold(0, (a, b) => a + b);
      if (shares.values.any((v) => v < 0)) {
        problem = '사람마다 금액을 입력해주세요. 안 내는 사람은 0으로 적어요.';
        field = members
            .firstWhere((m) => (int.tryParse(m.share.text.trim()) ?? -1) < 0)
            .share;
      } else if (sum != total) {
        problem = '사람마다 정한 금액의 합(${_won(sum)})이 한 달 금액(${_won(total)})과 달라요.';
      }
    }
    BankAccount? payerAccount;
    if (problem == null && !account.isEmpty) {
      try {
        payerAccount = account.read();
      } on StateError catch (e) {
        problem = e.message;
        field = account.problemField;
      }
    }
    if (problem != null) {
      final message = problem;
      await revealAndExplain(
        context,
        field,
        () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('확인해주세요'),
            content: Text(message),
            actions: [
              FilledButton(
                style: confirmStyle,
                onPressed: () => Navigator.pop(context),
                child: const Text('확인'),
              ),
            ],
          ),
        ),
      );
      return;
    }
    setState(() => busy = true);
    final draft = Subscription(
      id: s?.id ?? newId(),
      name: name.text.trim(),
      amount: total!,
      day: day,
      hour: hour,
      minute: minute,
      members: [
        for (final (i, m) in members.indexed)
          SubscriptionMember(
            id: m.id,
            name: names[i],
            joinedAt: m.id == payerId ? null : m.joinedAt,
            until: m.id == payerId ? null : m.until,
          ),
      ],
      payerId: payerId,
      meId: meId,
      createdAt: created,
      shares: shares,
      remindBefore: remindBefore,
      payerAccount: payerAccount,
      paid: s?.paid ?? const {},
      ledgerMonths: s?.ledgerMonths ?? const [],
      notifyBase: s?.notifyBase ?? 0,
    );
    final saved = await SubscriptionStore().save(draft);
    var allowed = true;
    try {
      allowed = await reminders.requestPermission();
      await reminders.schedule(saved);
    } catch (_) {
      allowed = false;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          allowed
              ? '매달 $day일 ${timeLabel(hour, minute)}에 알려드릴게요.'
              : '저장했어요. 알림을 받으려면 설정에서 퉁 알림을 허용해주세요.',
        ),
      ),
    );
    Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) {
    final iAmPayer = meId == payerId;
    return Scaffold(
      appBar: AppBar(title: Text(s == null ? '구독 추가' : '구독 수정')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          TextField(
            controller: name,
            maxLength: 20,
            decoration: const InputDecoration(
              labelText: '구독 이름',
              hintText: '예: 넷플릭스',
            ),
          ),
          TextField(
            controller: amount,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: '한 달 금액 (원)'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: day,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '결제일'),
            items: [
              for (var d = 1; d <= 31; d++)
                DropdownMenuItem(value: d, child: Text('매달 $d일')),
            ],
            onChanged: (v) => setState(() => day = v ?? day),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: hour,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '알림 시각'),
                  items: [
                    for (var h = 0; h < 24; h++)
                      DropdownMenuItem(
                        value: h,
                        child: Text(timeLabel(h, 0).replaceAll(':00', '시')),
                      ),
                  ],
                  onChanged: (v) => setState(() => hour = v ?? hour),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: minute,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '분'),
                  items: [
                    for (var m = 0; m < 60; m += 10)
                      DropdownMenuItem(
                        value: m,
                        child: Text('${m.toString().padLeft(2, '0')}분'),
                      ),
                  ],
                  onChanged: (v) => setState(() => minute = v ?? minute),
                ),
              ),
            ],
          ),
          if (day > 28)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '그 날이 없는 달은 마지막 날에 알려요.',
                style: TextStyle(fontSize: 12.5, color: toongSub),
              ),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('결제일 전날에도 알리기'),
            value: remindBefore,
            onChanged: (v) => setState(() => remindBefore = v),
          ),
          const Divider(),
          const Text(
            '함께 쓰는 사람',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const Text(
            '결제하는 사람을 고르고, 나는 ‘나’ 표시를 눌러 정해요. 중간에 들어오거나 '
            '빠지는 사람은 합류한 날과 마지막 달을 정해요.',
            style: TextStyle(fontSize: 12.5, color: toongSub),
          ),
          const SizedBox(height: 8),
          for (final (i, m) in members.indexed) _memberRow(i, m),
          if (members.length < 20)
            TextButton.icon(
              onPressed: () => setState(() => members.add(newMember())),
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('사람 추가'),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('사람마다 금액 직접 정하기'),
            subtitle: Text(
              custom ? '합이 한 달 금액과 같아야 해요.' : '똑같이 나누고 잔돈은 결제하는 사람이 내요.',
              style: const TextStyle(fontSize: 12.5),
            ),
            value: custom,
            onChanged: (v) => setState(() => custom = v),
          ),
          const Divider(),
          Text(
            iAmPayer ? '송금받을 내 계좌 (선택)' : '결제하는 사람 계좌 (선택)',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          Text(
            iAmPayer ? '요청 글에 함께 넣어요.' : '넣어 두면 결제일에 ‘송금하기’로 바로 보낼 수 있어요.',
            style: const TextStyle(fontSize: 12.5, color: toongSub),
          ),
          const SizedBox(height: 8),
          AccountFields(controller: account),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: busy ? null : save,
            child: Text(busy ? '저장 중…' : '저장'),
          ),
        ],
      ),
    );
  }

  Widget _memberRow(int index, _MemberDraft m) {
    final total = int.tryParse(amount.text) ?? 0;
    final each = members.isEmpty ? 0 : total ~/ members.length;
    final left = total - each * members.length;
    final equalShare = each + (m.id == payerId ? left : 0);
    final now = DateTime.now();
    final payer = m.id == payerId;
    final line = Row(
      children: [
        Expanded(
          child: TextField(
            controller: m.name,
            decoration: InputDecoration(
              labelText: '이름 ${index + 1}',
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: 6),
        if (custom)
          SizedBox(
            width: 92,
            child: TextField(
              controller: m.share,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(labelText: '금액', isDense: true),
            ),
          )
        else
          SizedBox(
            width: 72,
            child: Text(
              _won(equalShare),
              textAlign: TextAlign.right,
              style: const TextStyle(color: toongSub, fontSize: 13),
            ),
          ),
        ChoiceChip(
          label: const Text('결제'),
          selected: payerId == m.id,
          onSelected: (_) => setState(() => payerId = m.id),
          visualDensity: VisualDensity.compact,
        ),
        ChoiceChip(
          label: const Text('나'),
          selected: meId == m.id,
          onSelected: (_) => setState(() => meId = m.id),
          visualDensity: VisualDensity.compact,
        ),
        IconButton(
          tooltip: '이름 ${index + 1} 빼기',
          onPressed: members.length <= 2 || m.id == meId || m.id == payerId
              ? null
              : () => setState(() {
                  members.removeAt(index);
                  m.dispose();
                }),
          icon: const Icon(Icons.close, size: 18),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          line,
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: payer
                ? const Text(
                    '결제하는 사람 · 결제일에 내요',
                    style: TextStyle(fontSize: 12.5, color: toongSub),
                  )
                : Wrap(
                    spacing: 6,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.login, size: 16),
                        label: Text(
                          m.joinedAt == null
                              ? '처음부터 · 매달 $day일'
                              : '${_dateLabel(m.joinedAt!, now)} 합류 · 매달 ${m.joinedAt!.day}일',
                        ),
                        tooltip: '이름 ${index + 1} 합류한 날',
                        onPressed: () => pickJoin(m),
                        visualDensity: VisualDensity.compact,
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.logout, size: 16),
                        label: Text(
                          m.until == null
                              ? '계속 함께'
                              : '${_monthLabel(m.until!, now)}까지',
                        ),
                        tooltip: '이름 ${index + 1} 마지막 달',
                        onPressed: () => pickUntil(m),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// 구독 하나: 이번 달 낸 사람 체크, 요청 글 복사, 송금하기, 지난달 기록.
class SubscriptionDetailPage extends StatefulWidget {
  const SubscriptionDetailPage({super.key, required this.id, this.now});
  final String id;

  /// 테스트에서 오늘 날짜를 바꿔 끼운다.
  final DateTime? now;
  @override
  State<SubscriptionDetailPage> createState() => _SubscriptionDetailPageState();
}

class _SubscriptionDetailPageState extends State<SubscriptionDetailPage> {
  Subscription? sub;
  bool loaded = false;

  DateTime get now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final found = await SubscriptionStore().get(widget.id);
    if (mounted) {
      setState(() {
        sub = found;
        loaded = true;
      });
    }
  }

  Future<void> toggle(String month, SubscriptionMember m, bool value) async {
    final updated = sub!.markPaid(month, m.id, value);
    final saved = await SubscriptionStore().save(updated);
    if (mounted) setState(() => sub = saved);
    // 받음으로 표시하면 다음 날 '아직 못 받았어요' 알림이 빠지도록 다시 예약한다.
    try {
      await reminders.schedule(saved);
    } catch (_) {}
  }

  Future<void> edit() async {
    final saved = await Navigator.push<Subscription>(
      context,
      MaterialPageRoute(builder: (_) => SubscriptionEditPage(initial: sub)),
    );
    if (saved != null && mounted) setState(() => sub = saved);
  }

  Future<void> delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('구독을 지울까요?'),
        content: const Text('결제일 알림도 함께 지워져요. 가계부에 넣은 기록은 남아요.'),
        actions: [
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: toongDanger,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('취소'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  style: confirmStyle,
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('확인'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await reminders.cancel(sub!);
    } catch (_) {}
    await SubscriptionStore().remove(sub!.id);
    if (mounted) Navigator.pop(context);
  }

  Future<void> copyRequest(DateTime month) async {
    await Clipboard.setData(ClipboardData(text: requestText(sub!, month)));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('요청 글을 복사했어요. 단톡방에 붙여넣어 보내세요.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = sub;
    if (s == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('정기 구독')),
        body: Center(
          child: loaded
              ? const Text('지워진 구독이에요.')
              : const CircularProgressIndicator(),
        ),
      );
    }
    final month = DateTime(now.year, now.month);
    final key = monthKey(month);
    final paid = s.paidIn(key);
    final dues = s.duesIn(month.year, month.month);
    final late = s.iAmPayer ? s.overdue(now) : <Due>[];
    final latePast = late.where((d) => monthKey(d.date) != key).toList();
    final next = subscriptionAlerts(s, now, months: 2).firstOrNull;
    final today = DateTime(now.year, now.month, now.day);
    final myDate = s.members
        .where((m) => m.id == s.meId)
        .map((m) => s.dueDate(m, month.year, month.month))
        .firstOrNull;
    final myShare = s.shareIn(month.year, month.month)[s.meId] ?? 0;
    final resting = [
      for (final m in s.members)
        if (m.id != s.payerId && s.dueDate(m, month.year, month.month) == null)
          m,
    ];
    final history = [
      for (
        var m = DateTime(month.year, month.month - 1);
        !m.isBefore(DateTime(s.createdAt.year, s.createdAt.month));
        m = DateTime(m.year, m.month - 1)
      )
        m,
    ].take(12).toList();
    final got = s.iAmPayer ? '받음' : '보냄';
    String status(Due d) {
      if (paid.contains(d.member.id)) return got;
      final days = d.date.difference(today).inDays;
      if (days > 0) return 'D-$days';
      if (days == 0) return '오늘';
      return '${-days}일 지남';
    }

    final left = dues
        .where((d) => !paid.contains(d.member.id))
        .fold(0, (a, d) => a + d.amount);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.name),
        actions: [
          IconButton(
            onPressed: edit,
            icon: const Icon(Icons.edit_outlined),
            tooltip: '수정',
          ),
          IconButton(
            onPressed: delete,
            icon: const Icon(Icons.delete_outline),
            tooltip: '구독 지우기',
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          Text(
            '${_won(s.amount)} · 매달 ${s.day}일',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          Text(
            '결제 ${s.memberName(s.payerId)}'
            '${next == null ? '' : ' · 다음 알림 ${next.at.month}월 ${next.at.day}일 ${timeLabel(s.hour, s.minute)}'}'
            '${s.remindBefore ? ' (전날도)' : ''}',
            style: const TextStyle(color: toongSub),
          ),
          if (latePast.isNotEmpty) ...[
            const SizedBox(height: 16),
            Card(
              color: toongDanger.withValues(alpha: 0.08),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '지난달까지 못 받은 돈',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: toongDanger,
                      ),
                    ),
                    for (final d in latePast)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(d.member.name),
                        subtitle: Text(
                          '${_dateLabel(d.date, now)} · ${_won(d.amount)} · '
                          '${today.difference(d.date).inDays}일 지남',
                          style: const TextStyle(color: toongDanger),
                        ),
                        value: false,
                        onChanged: (_) =>
                            toggle(monthKey(d.date), d.member, true),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.iAmPayer ? '${month.month}월 받을 돈' : '${month.month}월 정산',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  Text(
                    dues.isEmpty
                        ? '${s.memberName(s.payerId)} 님에게 보낼 돈'
                        : '${dues.length}명 중 ${dues.where((d) => paid.contains(d.member.id)).length}명 $got'
                              '${left > 0 ? ' · 남은 금액 ${_won(left)}' : ''}',
                    style: const TextStyle(color: toongSub, fontSize: 13),
                  ),
                  for (final d in dues)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${d.member.name}${d.member.id == s.meId ? ' (나)' : ''}',
                      ),
                      subtitle: Text(
                        '${d.date.day}일 · ${_won(d.amount)} · ${status(d)}',
                        style: status(d).endsWith('지남')
                            ? const TextStyle(color: toongDanger)
                            : null,
                      ),
                      value: paid.contains(d.member.id),
                      onChanged: (v) => toggle(key, d.member, v ?? false),
                    ),
                  if (dues.isEmpty) const Text('이번 달 나눠 낼 사람이 없어요.'),
                  for (final m in resting)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        m.until != null && m.until!.compareTo(key) < 0
                            ? '${m.name} · ${_monthLabel(m.until!, now)}까지 함께했어요'
                            : '${m.name} · ${_dateLabel(s.startOf(m), now)}부터 함께해요',
                        style: const TextStyle(color: toongSub, fontSize: 13),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => copyRequest(month),
            icon: const Icon(Icons.copy),
            label: const Text('요청 글 복사'),
          ),
          if (!s.iAmPayer &&
              s.payerAccount != null &&
              myDate != null &&
              myShare > 0 &&
              !paid.contains(s.meId))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton.icon(
                onPressed: () async {
                  final opened = await showSendSheet(
                    context,
                    to: s.memberName(s.payerId),
                    amount: myShare,
                    amountText: _won(myShare),
                    account: s.payerAccount!,
                  );
                  if (opened && mounted) {
                    final me = s.members.firstWhere((m) => m.id == s.meId);
                    await toggle(key, me, true);
                  }
                },
                icon: const Icon(Icons.send),
                label: Text('${_won(myShare)} 송금하기'),
              ),
            ),
          TextButton.icon(
            onPressed: () async {
              try {
                await reminders.showNow(s);
              } catch (_) {}
            },
            icon: const Icon(Icons.notifications_outlined),
            label: const Text('알림 미리 보기'),
          ),
          if (myShare > 0)
            Text(
              '${s.iAmPayer ? '결제일' : '보낼 날'}이 지나면 그 달 내 몫을 가계부에 ‘구독’으로 적어요.',
              style: const TextStyle(fontSize: 12.5, color: toongSub),
            ),
          if (history.isNotEmpty) ...[
            const SizedBox(height: 18),
            const Text(
              '지난 달',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            for (final m in history)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${m.year}년 ${m.month}월'),
                trailing: Text(
                  '${s.duesIn(m.year, m.month).where((x) => s.paidIn(monthKey(m)).contains(x.member.id)).length}'
                  '/${s.duesIn(m.year, m.month).length}명 $got',
                ),
              ),
          ],
        ],
      ),
    );
  }
}
