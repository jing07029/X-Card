import 'package:flutter_test/flutter_test.dart';
import 'package:xcard_mobile/engine/pattern_matcher.dart';
import 'package:xcard_mobile/models/card_model.dart';
import 'package:xcard_mobile/models/rule_model.dart';

List<PlayingCard> cards(String line) => line
    .split(' ')
    .asMap()
    .entries
    .map((e) => PlayingCard(id: '${e.value}:${e.key}', kind: e.value))
    .toList();
const rule = RuleDefinition();
String sweep(String line, {String? previous, RuleDefinition config = rule}) {
  final result = smartSelectFromSweep(
    cards(line),
    previous == null ? null : evaluatePlay(cards(previous), config)!,
    config,
  );
  return result.cardIds.map((id) => id.split(':').first).join(' ');
}

void main() {
  const examples = {
    'single': '3',
    'pair': '3 3',
    'triple': '5 5 5',
    'triple_single': '6 6 6 A',
    'triple_pair': '4 4 4 A A',
    'straight': '3 4 5 6 7',
    'double_straight': '4 4 5 5 6 6',
    'airplane': '5 5 5 6 6 6',
    'airplane_single': '5 5 5 6 6 6 A A',
    'airplane_pair': '5 5 5 6 6 6 A A 2 2',
    'four_two_single': '4 4 4 4 7 7',
    'four_two_pair': '4 4 4 4 7 7 8 8',
    'bomb': '9 9 9 9',
    'rocket': 'BJ SJ',
  };
  for (final e in examples.entries) {
    test(e.key, () {
      final hand = cards(e.value);
      final result = evaluatePlay(hand, rule)!;
      expect(result.patternType, e.key);
      expect(result.length, hand.length);
      expect(result.cardIds, hand.map((c) => c.id));
    });
  }
  test('invalid ranks, repeated IDs, runs over A or repeated pair wings', () {
    final card = cards('3').first;
    expect(evaluatePlay([card, card], rule), isNull);
    expect(evaluatePlay([], rule), isNull);
    for (final line in [
      'X',
      '3 5',
      'J Q K A 2',
      '3 3 3 3 3',
      '4 4 4 4 5 5 5 5',
      '3 3 3 4 4 4 6 6 6 6',
    ]) {
      expect(evaluatePlay(cards(line), rule), isNull, reason: line);
    }
  });
  test('precedence, highest core and custom order', () {
    final hand = cards('3 3 3 4 4 4 5 5 5 6 6 6');
    expect(evaluatePlay(hand, rule)!.patternType, 'airplane');
    expect(
      evaluatePlay(
        hand,
        const RuleDefinition(
          judging: JudgingConfig(allowedPatterns: ['airplane_single']),
        ),
      )!.mainRank,
      3,
    );
    expect(
      evaluatePlay(
        cards('3'),
        RuleDefinition(rankOrder: kDefaultRanks.reversed.toList()),
      )!.mainRank,
      14,
    );
  });
  test('canBeat checks type, length, rank and configured power overrides', () {
    bool beat(String a, String b, [RuleDefinition r = rule]) =>
        canBeat(evaluatePlay(cards(a), r)!, evaluatePlay(cards(b), r)!, r);
    expect(beat('4 4', '3 3'), isTrue);
    expect(beat('4 4', '4 4'), isFalse);
    expect(beat('4', '3 3'), isFalse);
    expect(beat('4 5 6 7 8 9', '3 4 5 6 7'), isFalse);
    expect(beat('3 3 3 3', 'BJ'), isTrue);
    expect(beat('BJ SJ', 'A A A A'), isTrue);
    expect(beat('BJ SJ', 'BJ SJ'), isFalse);
    const disabled = RuleDefinition(
      judging: JudgingConfig(bombBeatsNonBomb: false, rocketBeatsAll: false),
    );
    expect(beat('3 3 3 3', 'BJ', disabled), isFalse);
    expect(beat('BJ SJ', '3', disabled), isFalse);
  });
  test('extract runs and airplanes', () {
    expect(sweep('3 3 4 5 6 7'), '3 4 5 6 7');
    expect(sweep('3 3 4 4 4 5 5'), '3 3 4 4 5 5');
    expect(sweep('3 3 3 4 4 4 7'), '3 3 3 4 4 4');
  });
  test('weakest winning response preserves bombs and rockets', () {
    expect(sweep('3 3 6 6 5 5', previous: '4 4'), '5 5');
    expect(sweep('4 4 4 4 6', previous: '3'), '6');
    expect(sweep('SJ BJ 4', previous: '3'), '4');
    expect(sweep('4 4 4 4 SJ BJ', previous: '2 2'), '4 4 4 4');
  });
  test('bounded any alternatives escape triple-single', () {
    const any = RuleDefinition(
      judging: JudgingConfig(allowedPatterns: [...kDefaultPatterns, 'any']),
    );
    final ranks = sweep(
      '5 5 5 6 6 6',
      previous: '3 3 4 4',
      config: any,
    ).split(' ');
    expect(ranks, unorderedEquals(['5', '5', '6', '6']));
  });
  test('singleton substitutions escape a straight', () {
    const any = RuleDefinition(
      judging: JudgingConfig(allowedPatterns: [...kDefaultPatterns, 'any']),
    );
    expect(sweep('3 4 5 6 7 8', previous: '3 3 4 5 6', config: any),
        '3 4 5 6 8');
  });

  test('longest airplane precedes combinatorial attachments', () {
    final hand = cards('3 4 5 6 7 8 9 10 J Q K A'.split(' ')
        .map((r) => '$r $r $r $r').join(' '));
    final result = smartSelectFromSweep(hand, null, rule);
    expect(result.evaluated!.patternType, 'airplane');
    expect(result.cardIds, hasLength(36));
  });

  test('manual keeps sweep intact', () {
    const manual = RuleDefinition(
      judging: JudgingConfig(mode: 'manual_judge', winCondition: 'manual_vote'),
    );
    final result = smartSelectFromSweep(cards('3 3 4 5 6 7'), null, manual);
    expect(result.evaluated!.patternType, 'any');
    expect(result.smartMatched, isFalse);
    expect(result.cardIds, hasLength(6));
  });
  test('20-card sweep stays within 50 ms', () {
    final hand = cards('3 3 3 4 4 4 5 5 5 6 6 6 7 7 8 9 10 J Q K');
    smartSelectFromSweep(hand, null, rule);
    final timer = Stopwatch()..start();
    final result = smartSelectFromSweep(hand, null, rule);
    timer.stop();
    expect(result.smartMatched, isTrue);
    expect(timer.elapsedMicroseconds, lessThan(50000));
  });
}
