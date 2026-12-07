import 'package:flutter_test/flutter_test.dart';
import 'package:toong/domain/split.dart';

void main() {
  test('이름에서 수량을 읽는다', () {
    expect(parseQuantity('치킨 ×7'), (base: '치킨', quantity: 7));
    expect(parseQuantity('삼겹살 x4'), (base: '삼겹살', quantity: 4));
    expect(parseQuantity('맥주 3개'), (base: '맥주', quantity: 3));
    expect(parseQuantity('곱창 2인분'), (base: '곱창', quantity: 2));
    expect(parseQuantity('콜라'), (base: '콜라', quantity: 1));
    expect(parseQuantity('2080 치약'), (base: '2080 치약', quantity: 1));
  });

  test('금액은 수량 비율대로 나누고 합은 그대로다', () {
    expect(splitAmount(70000, 4, 7), (part: 40000, rest: 30000));
    expect(splitAmount(10000, 1, 3), (part: 3333, rest: 6667));
    expect(() => splitAmount(10000, 3, 3), throwsArgumentError);
    expect(withQuantity('치킨', 3), '치킨 ×3');
    expect(withQuantity('치킨', 1), '치킨');
  });
}
