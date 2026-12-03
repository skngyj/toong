import 'dart:math';

/// 확률 비율로 정할 수 있는 칸 수(후보마다 1~10).
const drawWeightMin = 1;
const drawWeightMax = 10;

/// [weights] 비율대로 한 칸을 뽑아 그 위치를 돌려준다. 비율은 모두 1 이상이어야 한다.
int pickWeighted(List<int> weights, Random random) {
  final total = weights.fold(0, (sum, w) => sum + w);
  var x = random.nextInt(total);
  for (var i = 0; i < weights.length; i++) {
    if (x < weights[i]) return i;
    x -= weights[i];
  }
  return weights.length - 1;
}

/// 비율을 퍼센트(소수점 없이)로 바꾼다. 합이 100이 되도록 나머지는 큰 소수부터 1씩 나눈다.
List<int> weightPercents(List<int> weights) {
  final total = weights.fold(0, (sum, w) => sum + w);
  if (total == 0) return [for (final _ in weights) 0];
  final exact = [for (final w in weights) w * 100 / total];
  final result = [for (final e in exact) e.floor()];
  final order = List.generate(weights.length, (i) => i)
    ..sort((a, b) => (exact[b] - result[b]).compareTo(exact[a] - result[a]));
  var left = 100 - result.fold(0, (sum, p) => sum + p);
  for (final i in order) {
    if (left == 0) break;
    result[i]++;
    left--;
  }
  return result;
}

/// 돌림판 칸: 사람마다 정수 퍼센트(내림)를 나누고, 나누고 남은 퍼센트는 "다시" 칸이 된다.
/// "다시"에 멈추면 다시 돌린다. 그래서 화면에 보이는 퍼센트가 그대로 실제 확률의 비율이고,
/// 누구도 남는 1%를 더 가져가지 않는다.
({List<int> percents, int redo}) drawSlots(List<int> weights) {
  final total = weights.fold(0, (sum, w) => sum + w);
  if (total == 0) return (percents: [for (final _ in weights) 0], redo: 0);
  final percents = [for (final w in weights) w * 100 ~/ total];
  return (percents: percents, redo: 100 - percents.fold(0, (a, b) => a + b));
}
