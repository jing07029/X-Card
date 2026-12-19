import 'dart:math';

import '../models/card_model.dart';
import '../models/room_model.dart';
import '../models/rule_model.dart';

const kPatternLabels = {
  'single': '单张',
  'pair': '对子',
  'triple': '三张',
  'triple_single': '三带一',
  'triple_pair': '三带二',
  'straight': '顺子',
  'double_straight': '连对',
  'airplane': '飞机',
  'airplane_single': '飞机带单',
  'airplane_pair': '飞机带对',
  'four_two_single': '四带二单',
  'four_two_pair': '四带两对',
  'bomb': '炸弹',
  'rocket': '王炸',
  'any': '自由出牌',
};

class SmartSweepResult {
  final List<String> cardIds;
  final EvaluatedPlay? evaluated;
  final bool smartMatched;
  String get label => kPatternLabels[evaluated?.patternType] ?? '';
  const SmartSweepResult(this.cardIds, this.evaluated, this.smartMatched);
}

EvaluatedPlay? evaluatePlay(List<PlayingCard> cards, RuleDefinition rule) =>
    _Matcher(rule).evaluate(cards);

bool canBeat(
  EvaluatedPlay candidate,
  EvaluatedPlay previous,
  RuleDefinition rule,
) {
  final c = candidate.patternType, p = previous.patternType, j = rule.judging;
  if (p == 'rocket' && j.rocketBeatsAll) return false;
  if (c == 'rocket' && j.rocketBeatsAll) return true;
  if (j.bombBeatsNonBomb && (p == 'bomb') != (c == 'bomb')) return c == 'bomb';
  return c == p &&
      candidate.length == previous.length &&
      candidate.mainRank > previous.mainRank;
}

const _groups = ['single', 'pair', 'triple', 'bomb'];
const _runs = [
  'straight',
  'double_straight',
  'airplane',
  'airplane_single',
  'airplane_pair',
];

class _Matcher {
  final JudgingConfig j;
  final Map<String, int> ranks;
  final int maximum;
  _Matcher(RuleDefinition rule)
    : j = rule.judging,
      ranks = rule.rankOrder.asMap().map((i, k) => MapEntry(k, i)),
      maximum = rule.rankOrder.indexOf(rule.judging.straightMaxKind);
  int minimum(int unit) => switch (unit) {
    1 => j.straightMinLength,
    2 => j.doubleStraightMinPairs,
    _ => 2,
  };

  EvaluatedPlay? evaluate(List<PlayingCard> cards) {
    final n = cards.length;
    if (n == 0) return null;
    final ids = <String>{}, counts = <int, int>{};
    for (final c in cards) {
      final r = ranks[c.kind];
      if (r == null || !ids.add(c.id)) return null;
      counts[r] = (counts[r] ?? 0) + 1;
    }
    final keys = counts.keys.toList()..sort();
    final top = keys.last, size = keys.length;
    EvaluatedPlay play(String pattern, int rank) => EvaluatedPlay(
      patternType: pattern,
      mainRank: rank,
      length: n,
      cardIds: ids.toList(),
    );
    final allowed = j.allowedPatterns.contains;
    if (n == 2 &&
        counts.containsKey(ranks['SJ']) &&
        counts.containsKey(ranks['BJ']) &&
        allowed('rocket')) {
      return play('rocket', top);
    }
    if (size == 1 && n <= 4 && allowed(_groups[n - 1])) {
      return play(_groups[n - 1], top);
    }
    if (size == 2 && (n == 4 || n == 5) && counts.containsValue(3)) {
      final p = n == 4 ? 'triple_single' : 'triple_pair';
      if (allowed(p)) return play(p, keys.firstWhere((r) => counts[r] == 3));
    }
    if (top <= maximum && top - keys.first + 1 == size) {
      for (int unit = 1; unit <= 3; unit++) {
        final p = _runs[unit - 1];
        if (size >= minimum(unit) &&
            allowed(p) &&
            counts.values.every((v) => v == unit)) {
          return play(p, top);
        }
      }
    }
    // Check pure runs first. For ambiguous wings prefer the highest core.
    for (final unit in [4, 5]) {
      final k = n ~/ unit, p = _runs[unit - 1];
      if (k < 2 || n % unit != 0 || !allowed(p)) continue;
      if (unit == 5 &&
          (size != 2 * k || counts.values.where((v) => v == 2).length != k)) {
        continue;
      }
      int streak = 0;
      for (int r = maximum; r >= 0; r--) {
        streak = counts[r] == 3 ? streak + 1 : 0;
        if (streak == k) return play(p, r + k - 1);
      }
    }
    for (final r in keys.reversed) {
      if (counts[r] != 4) continue;
      if (n == 6 && allowed('four_two_single')) {
        return play('four_two_single', r);
      }
      if (n == 8 &&
          size == 3 &&
          counts.values.where((v) => v == 2).length == 2 &&
          allowed('four_two_pair')) {
        return play('four_two_pair', r);
      }
    }
    return allowed('any') || j.mode == 'manual_judge' ? play('any', top) : null;
  }

  Iterable<List<PlayingCard>> candidates(
    List<PlayingCard> cards,
    EvaluatedPlay? previous,
  ) sync* {
    final groups = <int, List<PlayingCard>>{};
    for (final card in cards) {
      final r = ranks[card.kind];
      if (r != null) (groups[r] ??= []).add(card);
    }
    final keys = groups.keys.toList()..sort();
    final allowed = j.allowedPatterns.toSet();
    if (previous != null) {
      allowed.retainAll([
        previous.patternType,
        if (j.bombBeatsNonBomb) 'bomb',
        if (j.rocketBeatsAll) 'rocket',
      ]);
    }
    bool eligible(String p, int r) =>
        allowed.contains(p) &&
        (previous == null ||
            previous.patternType != p ||
            r > previous.mainRank);
    List<PlayingCard> base(List<int> core, int copies) => [
      for (final r in core) ...groups[r]!.take(copies),
    ];

    // Enumerate rank counts, never permutations of individual suits.
    Iterable<List<PlayingCard>> winged(
      List<int> core,
      int copies,
      int count,
      bool paired,
    ) sync* {
      final options = [
        for (final r in keys)
          if (!core.contains(r) && (!paired || groups[r]!.length >= 2))
            groups[r]!,
      ];
      final capacity = List.filled(options.length + 1, 0);
      for (int i = options.length - 1; i >= 0; i--) {
        capacity[i] = capacity[i + 1] + (paired ? 1 : options[i].length);
      }
      Iterable<List<PlayingCard>> select(
        int i,
        int left,
        List<PlayingCard> chosen,
      ) sync* {
        if (left == 0) {
          yield chosen;
          return;
        }
        if (capacity[i] < left) return;
        final g = options[i];
        for (int take = paired ? 1 : min(left, g.length); take >= 0; take--) {
          yield* select(i + 1, left - take, [
            ...chosen,
            ...g.take(paired ? 2 * take : take),
          ]);
        }
      }

      yield* select(0, count, base(core, copies));
    }

    for (final r in keys) {
      final group = groups[r]!;
      for (int n = 1; n <= min(4, group.length); n++) {
        if (eligible(_groups[n - 1], r)) yield group.sublist(0, n);
      }
    }
    final small = groups[ranks['SJ']], big = groups[ranks['BJ']];
    if (allowed.contains('rocket') && small != null && big != null) {
      yield [small.first, big.first];
    }
    for (final unit in const [3, 2, 1, 5, 4]) {
      final p = _runs[unit - 1], copies = min(unit, 3);
      if (!allowed.contains(p)) continue;
      for (
        int k = min(maximum + 1, cards.length ~/ unit);
        k >= minimum(unit);
        k--
      ) {
        if (previous != null && previous.length != k * unit) continue;
        for (int top = k - 1; top <= maximum; top++) {
          if (!eligible(p, top)) continue;
          final core = [for (int i = top - k + 1; i <= top; i++) i];
          if (core.any((r) => (groups[r]?.length ?? 0) < copies)) continue;
          if (unit >= 4) {
            yield* winged(core, copies, k, unit == 5);
          } else {
            yield base(core, copies);
          }
        }
      }
    }
    for (final r in keys) {
      final group = groups[r]!;
      for (final (copies, wings, paired, p) in const [
        (3, 1, false, 'triple_single'),
        (3, 1, true, 'triple_pair'),
        (4, 2, false, 'four_two_single'),
        (4, 2, true, 'four_two_pair'),
      ]) {
        if (eligible(p, r) &&
            group.length >= copies &&
            (previous == null ||
                previous.length == copies + wings * (paired ? 2 : 1))) {
          yield* winged([r], copies, wings, paired);
        }
      }
    }
    if (previous?.patternType == 'any' && allowed.contains('any')) {
      yield* _freeResponses(groups, keys, previous!);
    }
  }

  Iterable<List<PlayingCard>> _freeResponses(
    Map<int, List<PlayingCard>> groups,
    List<int> keys,
    EvaluatedPlay previous,
  ) sync* {
    final rank = keys.where((r) => r > previous.mainRank).firstOrNull;
    final n = previous.length;
    if (rank == null || n <= 0) return;
    final top = groups[rank]!.first;
    final low = [
      top,
      ...keys.expand((r) => groups[r]!).where((c) => c != top).take(n - 1),
    ];
    if (low.length < n) return;
    yield low;
    final balanced = [top], counts = {rank: 1};
    while (balanced.length < n) {
      for (final r in keys) {
        final used = counts[r] ?? 0;
        if (used < groups[r]!.length) {
          balanced.add(groups[r]![used]);
          counts[r] = used + 1;
        }
        if (balanced.length == n) break;
      }
    }
    yield balanced;
    // Either seed may accidentally match a specific pattern.
    int alternatives = 1;
    for (final seed in [low, balanced]) {
      final used = _counts(seed);
      for (final kind in used.keys) {
        for (final other in keys) {
          final group = groups[other]!, index = used[group.first.kind] ?? 0;
          if (other == ranks[kind] || index >= group.length) continue;
          if (used[kind] == 1 && other < ranks[kind]!) continue;
          if (alternatives++ >= 64) return;
          yield [...seed]
            ..[seed.indexWhere((c) => c.kind == kind)] = group[index]
            ..sort((a, b) => ranks[a.kind]!.compareTo(ranks[b.kind]!));
        }
      }
    }
  }
}

Map<String, int> _counts(List<PlayingCard> cards) {
  final counts = <String, int>{};
  for (final c in cards) {
    counts[c.kind] = (counts[c.kind] ?? 0) + 1;
  }
  return counts;
}

int _breaksPower(Map<String, int> held, List<PlayingCard> cards) {
  final used = _counts(cards);
  for (final e in held.entries) {
    final n = e.value, u = used[e.key] ?? 0;
    if ((n - u) ~/ 4 + u ~/ 4 < n ~/ 4) return 1;
  }
  final s = held['SJ'] ?? 0,
      b = held['BJ'] ?? 0,
      x = used['SJ'] ?? 0,
      y = used['BJ'] ?? 0;
  return min(x, y) + min(s - x, b - y) < min(s, b) ? 1 : 0;
}

bool _less(List<int> a, List<int> b) {
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return false;
}

SmartSweepResult smartSelectFromSweep(
  List<PlayingCard> sweptCards,
  EvaluatedPlay? previous,
  RuleDefinition rule,
) {
  final matcher = _Matcher(rule), whole = matcher.evaluate(sweptCards);
  var best = SmartSweepResult(
    sweptCards.map((c) => c.id).toList(),
    whole,
    false,
  );
  if (rule.judging.mode == 'manual_judge' ||
      sweptCards.length <= 1 ||
      whole != null && (previous == null || canBeat(whole, previous, rule))) {
    return best;
  }
  final held = _counts(sweptCards);
  List<int>? bestKey;
  final watch = Stopwatch()..start();
  for (final cards in matcher.candidates(sweptCards, previous).take(1500)) {
    if (watch.elapsedMicroseconds >= 25000) break;
    final play = matcher.evaluate(cards);
    if (play == null) continue;
    final p = play.patternType;
    if (previous == null
        ? (cards.length < 2 || p == 'any')
        : !canBeat(play, previous, rule)) {
      continue;
    }
    final key = previous == null
        ? [-cards.length, _runs.contains(p) ? 0 : 1, -play.mainRank]
        : [
            p == previous.patternType ? 0 : 1,
            _breaksPower(held, cards),
            p == 'rocket'
                ? 2
                : p == 'bomb'
                ? 1
                : 0,
            play.mainRank,
            play.length,
          ];
    if (bestKey == null || _less(key, bestKey)) {
      bestKey = key;
      best = SmartSweepResult(play.cardIds, play, true);
    }
  }
  return best;
}
