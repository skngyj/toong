import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'domain/bank.dart';
import 'theme.dart';

/// 이 기기에 저장한 내 계좌. 다음 방을 만들거나 들어갈 때 자동으로 채운다.
class MyAccountStore {
  static const _key = 'toong_my_account';

  Future<BankAccount?> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      return raw == null ? null : BankAccount.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  Future<void> save(BankAccount? account) async {
    final prefs = await SharedPreferences.getInstance();
    if (account == null) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(_key, jsonEncode(account.toJson()));
    }
  }
}

/// 은행·계좌번호·예금주 입력 칸. [controller]로 값을 읽고 채운다.
/// 은행 로고. 로고 이미지가 없으면 이름 첫 글자를 둥근 네모에 넣는다.
class BankLogo extends StatelessWidget {
  const BankLogo({
    super.key,
    required this.asset,
    required this.name,
    this.size = 24,
  });
  final String? asset;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.25);
    final image = asset;
    if (image != null) {
      return ClipRRect(
        borderRadius: radius,
        child: Image.asset(
          image,
          width: size,
          height: size,
          semanticLabel: name,
        ),
      );
    }
    // 'BNK부산은행'은 '부'처럼 한글 한 글자를 고르고, 'iM뱅크(대구)'처럼 한글이 은행·뱅크·괄호뿐이면
    // 'iM'처럼 앞 두 글자를 쓴다.
    final hangul = RegExp(r'[가-힣]')
        .firstMatch(name.replaceAll(RegExp(r'은행|뱅크|뱅킹|\(.*\)'), ''));
    final letter =
        hangul?.group(0) ??
        (name.isEmpty ? '?' : name.substring(0, name.length < 2 ? 1 : 2));
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: toongLine, borderRadius: radius),
      child: Text(
        letter,
        style: TextStyle(
          fontSize: size * 0.5,
          fontWeight: FontWeight.bold,
          color: toongSub,
        ),
      ),
    );
  }
}

class AccountFields extends StatefulWidget {
  const AccountFields({super.key, required this.controller});
  final AccountController controller;
  @override
  State<AccountFields> createState() => _AccountFieldsState();
}

/// [AccountFields]의 값. 모두 비었으면 [isEmpty].
class AccountController {
  AccountController([BankAccount? initial])
    : bank = initial?.bank,
      number = TextEditingController(text: initial?.number),
      holder = TextEditingController(text: initial?.holder);
  String? bank;
  final TextEditingController number;
  final TextEditingController holder;

  bool get isEmpty =>
      bank == null && number.text.trim().isEmpty && holder.text.trim().isEmpty;

  /// 잘못 입력된 칸. 은행을 안 골랐거나 계좌번호가 틀리면 계좌번호 칸, 예금주가 틀리면 예금주 칸.
  TextEditingController get problemField =>
      bank != null && isValidAccountNumber(number.text) ? holder : number;

  /// 입력이 맞으면 계좌, 아니면 이유를 담은 [StateError]를 던진다.
  BankAccount read() {
    final holderText = holder.text.trim();
    if (bank == null) throw StateError('은행을 골라주세요.');
    if (!isValidAccountNumber(number.text)) {
      throw StateError('계좌번호는 숫자 8~20자리로 입력해주세요. 하이픈(-)은 넣어도 돼요.');
    }
    if (holderText.isEmpty || holderText.length > 20) {
      throw StateError('예금주를 20자 이내로 입력해주세요.');
    }
    return BankAccount(
      bank: bank!,
      number: number.text.trim(),
      holder: holderText,
    );
  }

  void fill(BankAccount account) {
    bank = account.bank;
    number.text = account.number;
    holder.text = account.holder;
  }

  void dispose() {
    number.dispose();
    holder.dispose();
  }
}

class _AccountFieldsState extends State<AccountFields> {
  /// 목록 안의 "은행", "증권사" 제목. 고를 수 없다.
  static DropdownMenuItem<String> _sectionItem(String title) =>
      DropdownMenuItem<String>(
        enabled: false,
        value: '#$title',
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: toongSub,
          ),
        ),
      );

  static DropdownMenuItem<String> _bankItem(Bank b) => DropdownMenuItem(
    value: b.code,
    child: Row(
      children: [
        BankLogo(asset: bankLogo(b.code), name: b.name),
        const SizedBox(width: 10),
        Expanded(child: Text(b.name, overflow: TextOverflow.ellipsis)),
      ],
    ),
  );

  AccountController get c => widget.controller;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      DropdownButtonFormField<String>(
        initialValue: c.bank,
        isExpanded: true,
        decoration: const InputDecoration(labelText: '은행·증권사'),
        items: [
          _sectionItem('은행'),
          for (final b in banks) _bankItem(b),
          _sectionItem('증권사'),
          for (final b in securities) _bankItem(b),
        ],
        onChanged: (value) => setState(() => c.bank = value),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: c.number,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'[0-9-]')),
          LengthLimitingTextInputFormatter(24),
        ],
        decoration: const InputDecoration(
          labelText: '계좌번호',
          hintText: '숫자만 또는 하이픈(-) 포함',
        ),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: c.holder,
        maxLength: 20,
        decoration: const InputDecoration(labelText: '예금주'),
      ),
    ],
  );
}

/// 계좌 입력 창의 결과. 지우기를 누르면 [account]가 null이다. 취소하면 창 자체가 null을 돌려준다.
typedef AccountEdit = ({BankAccount? account});

/// 계좌를 등록·수정하는 창.
Future<AccountEdit?> showAccountDialog(
  BuildContext context, {
  required String title,
  BankAccount? initial,
  String? help,
}) => showDialog<AccountEdit>(
  context: context,
  builder: (_) => _AccountDialog(title: title, initial: initial, help: help),
);

class _AccountDialog extends StatefulWidget {
  const _AccountDialog({required this.title, this.initial, this.help});
  final String title;
  final BankAccount? initial;
  final String? help;
  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  late final controller = AccountController(widget.initial);
  String? error;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void submit() {
    try {
      Navigator.pop<AccountEdit>(context, (account: controller.read()));
    } on StateError catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.help != null) ...[
            Text(
              widget.help!,
              style: const TextStyle(fontSize: 13, color: toongSub),
            ),
            const SizedBox(height: 12),
          ],
          AccountFields(controller: controller),
          if (error != null)
            Text(
              error!,
              style: const TextStyle(color: toongDanger, fontSize: 13),
            ),
          if (widget.initial != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () =>
                    Navigator.pop<AccountEdit>(context, (account: null)),
                icon: const Icon(Icons.delete_outline, size: 18),
                label: const Text('계좌 지우기'),
              ),
            ),
        ],
      ),
    ),
    actions: [
      Row(
        children: [
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: toongDanger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(context),
              child: const Text('취소'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton(
              style: confirmStyle,
              onPressed: submit,
              child: const Text('확인'),
            ),
          ),
        ],
      ),
    ],
  );
}

/// 은행 앱을 연다. 결과: 'opened'(앱을 열었음), 'store'(Play 스토어 검색을 열었음), 'none'.
/// 위젯 테스트에서 바꿔 끼울 수 있게 변수로 둔다.
Future<String> Function(BankApp app) openBankApp = _openWithChannel;

const _bankChannel = MethodChannel('toong/bank_app');

Future<String> _openWithChannel(BankApp app) async {
  try {
    return await _bankChannel.invokeMethod<String>('open', {
          'package': app.package,
          'name': app.name,
        }) ??
        'none';
  } on MissingPluginException {
    return 'none';
  } on PlatformException {
    return 'none';
  }
}

/// 송금 창. 받는 사람 계좌와 금액을 보여주고, 은행 앱을 고르면 계좌를 복사한 뒤 그 앱을 연다.
/// 은행 앱을 열었으면 true를 돌려준다(돌아왔을 때 송금 완료를 물어보기 위해).
Future<bool> showSendSheet(
  BuildContext context, {
  required String to,
  required int amount,
  required String amountText,
  required BankAccount account,
}) async {
  final opened = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: toongCanvas,
    builder: (context) => _SendSheet(
      to: to,
      amount: amount,
      amountText: amountText,
      account: account,
    ),
  );
  return opened ?? false;
}

class _SendSheet extends StatelessWidget {
  const _SendSheet({
    required this.to,
    required this.amount,
    required this.amountText,
    required this.account,
  });
  final String to;
  final int amount;
  final String amountText;
  final BankAccount account;

  Future<void> copy(BuildContext context, String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$what을 복사했어요.')));
    }
  }

  Future<void> open(BuildContext context, BankApp app) async {
    await Clipboard.setData(ClipboardData(text: account.copyText));
    final result = await openBankApp(app);
    if (!context.mounted) return;
    if (result == 'none') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${app.name} 앱을 열 수 없어요. 계좌는 복사해 뒀어요.')),
      );
      return;
    }
    Navigator.pop(context, result == 'opened');
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$to 님에게 보내기',
              style: const TextStyle(fontSize: 15, color: toongSub),
            ),
            const SizedBox(height: 2),
            Text(
              amountText,
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: toongSoft,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      BankLogo(
                        asset: bankLogo(account.bank),
                        name: account.bankLabel,
                        size: 22,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${account.bankLabel} · 예금주 ${account.holder}',
                          style: const TextStyle(color: toongSub),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    account.number,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _CopyButton(
                          label: '계좌 복사',
                          onPressed: () =>
                              copy(context, account.copyText, '계좌번호'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _CopyButton(
                          label: '금액 복사',
                          onPressed: () => copy(context, '$amount', '금액'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            const Text(
              '송금할 앱',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 2),
            const Text(
              '누르면 계좌번호를 복사하고 그 앱을 열어요. 앱이 없으면 Play 스토어로 안내해요.',
              style: TextStyle(fontSize: 12.5, color: toongSub),
            ),
            const SizedBox(height: 12),
            // 이름 길이와 상관없이 같은 크기의 칸 4개씩 줄을 맞춘다.
            LayoutBuilder(
              builder: (context, box) {
                const columns = 4;
                const gap = 8.0;
                final width = (box.maxWidth - gap * (columns - 1)) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final app in bankApps)
                      SizedBox(
                        width: width,
                        child: _AppTile(
                          app: app,
                          onTap: () => open(context, app),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
  );
}

class _CopyButton extends StatelessWidget {
  const _CopyButton({required this.label, required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onPressed,
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 44),
      backgroundColor: toongCanvas,
    ),
    icon: const Icon(Icons.copy, size: 18),
    label: Text(label),
  );
}

/// 송금 앱 한 칸: 로고 위, 이름 아래(한 줄).
class _AppTile extends StatelessWidget {
  const _AppTile({required this.app, required this.onTap});
  final BankApp app;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: app.name,
    excludeSemantics: true,
    child: Material(
      color: toongSoft,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(
          height: 84,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              BankLogo(asset: appLogo(app), name: app.name, size: 32),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                // 긴 이름은 줄을 바꾸지 않고 글자를 조금 줄여 한 줄에 맞춘다.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    app.name,
                    maxLines: 1,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
