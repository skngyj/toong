/// 항목 나누기: "치킨 ×7"을 먹은 사람이 다른 두 묶음("치킨 ×4", "치킨 ×3")으로 나눈다.
library;

/// 이름 끝의 수량 표시("×7", "x7", "*7", " 7개")를 읽는다. 없으면 수량 1.
({String base, int quantity}) parseQuantity(String name) {
  final text = name.trim();
  final match = RegExp(r'^(.*?)\s*(?:[×xX*]\s*(\d{1,3})|(\d{1,3})\s*(?:개|인분))$')
      .firstMatch(text);
  if (match == null) return (base: text, quantity: 1);
  final quantity = int.parse(match.group(2) ?? match.group(3)!);
  final base = match.group(1)!.trim();
  if (base.isEmpty || quantity < 1) return (base: text, quantity: 1);
  return (base: base, quantity: quantity);
}

/// 수량을 붙인 이름. 1개면 이름만.
String withQuantity(String base, int quantity) =>
    quantity < 2 ? base : '$base ×$quantity';

/// [amount]원짜리 [total]개 중 [part]개를 떼어 낸 두 금액. 합은 [amount]와 같고,
/// 나누어떨어지지 않는 몫은 남는 쪽(rest)에 붙는다.
({int part, int rest}) splitAmount(int amount, int part, int total) {
  if (total < 2 || part < 1 || part >= total) {
    throw ArgumentError('1개 이상, 전체보다 적게 나눠야 해요.');
  }
  final first = amount * part ~/ total;
  return (part: first, rest: amount - first);
}
