import 'package:flutter_test/flutter_test.dart';
import 'package:toong/main.dart';

void main() {
  test('웹 시연판 주소의 방 코드는 앱 링크로 한 번 보낸다', () async {
    expect(
      await webJoinLink(Uri.parse('https://toong.kro.kr/app/?c=AB12CD34'))
          .toList(),
      [Uri.parse('toong://join/AB12CD34')],
    );
    expect(
      await webJoinLink(Uri.parse('https://toong.kro.kr/app/')).toList(),
      isEmpty,
    );
  });
}
