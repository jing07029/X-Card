"""Exact multiset patterns and constructive hints.

Single wings may share ranks (including a pair or a triple); pair wings must
be distinct ranks. Wings never reuse a core rank. A pure airplane takes
precedence over an alternative winged interpretation. Ambiguous winged
airplanes use the highest valid core. Bombs are exactly four cards even with
two decks; rockets are exactly one SJ and one BJ.
"""

from collections import Counter, defaultdict
from dataclasses import dataclass
from itertools import combinations
from typing import Iterable

from xcard.models.cards import Card, sort_cards
from xcard.models.rules import RuleDefinition


@dataclass(frozen=True)
class EvaluatedPlay:
    pattern_type: str
    main_rank: int
    length: int  # Total number of cards, not just the core length.
    card_ids: tuple[str, ...] = ()

    def to_dict(self) -> dict:
        return {
            "pattern_type": self.pattern_type,
            "main_rank": self.main_rank,
            "length": self.length,
            "card_ids": list(self.card_ids),
        }


def _consecutive(ranks: list[int]) -> bool:
    return bool(ranks) and ranks == list(range(ranks[0], ranks[0] + len(ranks)))


def evaluate_play(cards: list[Card], rule: RuleDefinition) -> EvaluatedPlay | None:
    if not cards or len({c.id for c in cards}) != len(cards):
        return None
    ranks = {kind: i for i, kind in enumerate(rule.rank_order)}
    if any(c.kind not in ranks for c in cards):
        return None
    counts = Counter(ranks[c.kind] for c in cards)
    ordered = sorted(counts)
    n = len(cards)
    maximum = ranks[rule.judging.straight_max_kind]
    allowed = set(rule.judging.allowed_patterns)
    matches: list[tuple[str, int]] = []

    def match(pattern: str, rank: int) -> None:
        matches.append((pattern, rank))

    if n == 2 and {c.kind for c in cards} == {"SJ", "BJ"}:
        match("rocket", max(ordered))
    if n == 4 and len(counts) == 1:
        match("bomb", ordered[0])
    for size, pattern in ((1, "single"), (2, "pair"), (3, "triple")):
        if n == size and len(counts) == 1:
            match(pattern, ordered[0])
    for size, pattern, residual in ((4, "triple_single", [1]), (5, "triple_pair", [2])):
        if n == size and sorted(counts.values()) == sorted([3, *residual]):
            match(pattern, next(r for r, count in counts.items() if count == 3))
    for multiplicity, minimum, pattern in (
        (1, rule.judging.straight_min_length, "straight"),
        (2, rule.judging.double_straight_min_pairs, "double_straight"),
        (3, 2, "airplane"),
    ):
        if (
            len(counts) >= minimum
            and all(v == multiplicity for v in counts.values())
            and max(ordered) <= maximum
            and _consecutive(ordered)
        ):
            match(pattern, max(ordered))
    for unit, pattern in ((4, "airplane_single"), (5, "airplane_pair")):
        if n % unit or n // unit < 2:
            continue
        k = n // unit
        for top in range(maximum, k - 2, -1):
            core = set(range(top - k + 1, top + 1))
            if not all(counts[r] == 3 for r in core):
                continue
            wings = [v for r, v in counts.items() if r not in core]
            if (unit == 4 and sum(wings) == k) or (
                unit == 5 and len(wings) == k and all(v == 2 for v in wings)
            ):
                match(pattern, top)
                break
    for core, count in sorted(counts.items(), reverse=True):
        if count != 4:
            continue
        wings = [v for r, v in counts.items() if r != core]
        if n == 6 and sum(wings) == 2:
            match("four_two_single", core)
        if n == 8 and sorted(wings) == [2, 2]:
            match("four_two_pair", core)
    for pattern, rank in matches:
        if pattern in allowed:
            return EvaluatedPlay(pattern, rank, n, tuple(c.id for c in cards))
    if "any" in allowed or rule.judging.mode == "manual_judge":
        return EvaluatedPlay("any", max(ordered), n, tuple(c.id for c in cards))
    return None


def can_beat(
    candidate: EvaluatedPlay, previous: EvaluatedPlay, rule: RuleDefinition
) -> bool:
    c, p = candidate.pattern_type, previous.pattern_type
    if p == "rocket" and rule.judging.rocket_beats_all:
        return False
    if c == "rocket" and rule.judging.rocket_beats_all:
        return True
    if c == "bomb" and p != "bomb" and rule.judging.bomb_beats_non_bomb:
        return True
    if p == "bomb" and c != "bomb" and rule.judging.bomb_beats_non_bomb:
        return False
    return (
        c == p
        and candidate.length == previous.length
        and candidate.main_rank > previous.main_rank
    )


def _candidate_plays(
    hand: list[Card], rule: RuleDefinition, previous: EvaluatedPlay | None
) -> Iterable[list[Card]]:
    """Construct rank groups rather than searching all 2**len(hand) subsets."""
    groups: dict[int, list[Card]] = defaultdict(list)
    ranks = {kind: i for i, kind in enumerate(rule.rank_order)}
    for card in reversed(sort_cards(hand, rule.rank_order)):
        groups[ranks[card.kind]].append(card)
    keys = sorted(groups)
    allowed = set(rule.judging.allowed_patterns)
    if rule.judging.mode == "manual_judge":
        allowed.add("any")
    if previous:
        possible = {previous.pattern_type}
        if rule.judging.bomb_beats_non_bomb:
            possible.add("bomb")
        if rule.judging.rocket_beats_all:
            possible.add("rocket")
        allowed.intersection_update(possible)

    def winged(
        core: list[int], copies: int, wing_count: int, paired: bool
    ) -> Iterable[list[Card]]:
        base = [c for r in core for c in groups[r][:copies]]
        if paired:
            options = [r for r in keys if r not in core and len(groups[r]) >= 2]
            for wings in combinations(options, wing_count):
                yield base + [c for r in wings for c in groups[r][:2]]
        else:
            # Smallest rank multiset suffices unless its alternative interpretation
            # changes the evaluated type, so enumerate bounded rank compositions.
            options = [r for r in keys if r not in core]

            def select(
                index: int, left: int, chosen: list[Card]
            ) -> Iterable[list[Card]]:
                if left == 0:
                    yield base + chosen
                elif index < len(options):
                    group = groups[options[index]]
                    for take in range(min(len(group), left), -1, -1):
                        yield from select(index + 1, left - take, chosen + group[:take])

            yield from select(0, wing_count, [])

    for r in keys:
        for size, pattern in ((1, "single"), (2, "pair"), (3, "triple"), (4, "bomb")):
            if len(groups[r]) >= size and (
                pattern in allowed or (size == 1 and "any" in allowed)
            ):
                yield groups[r][:size]
        for copies, wings, paired, pattern in (
            (3, 1, False, "triple_single"),
            (3, 1, True, "triple_pair"),
            (4, 2, False, "four_two_single"),
            (4, 2, True, "four_two_pair"),
        ):
            size = copies + wings * (2 if paired else 1)
            if (
                pattern in allowed
                and len(groups[r]) >= copies
                and (previous is None or previous.length == size)
            ):
                yield from winged([r], copies, wings, paired)
    if (
        "SJ" in ranks
        and "BJ" in ranks
        and groups[ranks["SJ"]]
        and groups[ranks["BJ"]]
        and "rocket" in allowed
    ):
        yield [groups[ranks["SJ"]][0], groups[ranks["BJ"]][0]]
    maximum = ranks[rule.judging.straight_max_kind]
    for copies, minimum, pattern, unit in (
        (1, rule.judging.straight_min_length, "straight", 1),
        (2, rule.judging.double_straight_min_pairs, "double_straight", 2),
        (3, 2, "airplane", 3),
        (3, 2, "airplane_single", 4),
        (3, 2, "airplane_pair", 5),
    ):
        if pattern not in allowed:
            continue
        lengths = (
            range(minimum, maximum + 2)
            if previous is None
            else [previous.length // unit]
        )
        for length in lengths:
            if length < minimum or (previous and previous.length != length * unit):
                continue
            for start in range(maximum - length + 2):
                core = list(range(start, start + length))
                if not all(len(groups[r]) >= copies for r in core):
                    continue
                if unit in (4, 5):
                    yield from winged(core, copies, length, unit == 5)
                else:
                    yield [c for r in core for c in groups[r][:copies]]


def find_playable_hint(
    hand: list[Card], previous: EvaluatedPlay | None, rule: RuleDefinition
) -> list[str] | None:
    """Lowest ordinary rank first; preserve bombs/rocket where possible.

    Leading prefers a single, then pair. Responses must have the same type
    and length unless a configured bomb/rocket override applies.
    """
    if not hand:
        return None
    held = Counter(c.kind for c in hand)

    def breaks_power_group(cards: list[Card]) -> bool:
        used = Counter(c.kind for c in cards)
        # A whole bomb is a valid play; partial use must leave all held bombs intact.
        if any(
            (count - used[kind]) // 4 + used[kind] // 4 < count // 4
            for kind, count in held.items()
        ):
            return True
        rockets = min(held["SJ"], held["BJ"])
        return (
            min(used["SJ"], used["BJ"])
            + min(held["SJ"] - used["SJ"], held["BJ"] - used["BJ"])
            < rockets
        )

    best: tuple[tuple, list[str]] | None = None

    def consider(cards: list[Card], result: EvaluatedPlay) -> None:
        nonlocal best
        key = (
            breaks_power_group(cards),
            result.pattern_type == "rocket",
            result.pattern_type == "bomb",
            result.main_rank,
            result.length,
            tuple(sorted(c.id for c in cards)),
        )
        if best is None or key < best[0]:
            best = (key, [c.id for c in cards])

    if (
        previous
        and previous.pattern_type == "any"
        and (
            "any" in rule.judging.allowed_patterns
            or rule.judging.mode == "manual_judge"
        )
    ):
        ranks = {kind: i for i, kind in enumerate(rule.rank_order)}
        ordered = list(reversed(sort_cards(hand, rule.rank_order)))
        groups: dict[int, list[Card]] = defaultdict(list)
        for card in ordered:
            groups[ranks[card.kind]].append(card)
        # The smallest possible maximum rank that can beat the previous play.
        for maximum in range(previous.main_rank + 1, len(rule.rank_order)):
            pool = [c for c in ordered if ranks[c.kind] <= maximum]
            top = next((c for c in pool if ranks[c.kind] == maximum), None)
            if len(pool) < previous.length or top is None:
                continue
            keys = [r for r in sorted(groups) if r <= maximum]

            def select(
                index: int, left: int, chosen: list[Card]
            ) -> Iterable[list[Card]]:
                if left == 0:
                    if any(ranks[c.kind] == maximum for c in chosen):
                        yield chosen
                elif index < len(keys):
                    group = groups[keys[index]]
                    for take in range(min(left, len(group)), -1, -1):
                        yield from select(index + 1, left - take, chosen + group[:take])

            for subset in select(0, previous.length, []):
                result = evaluate_play(subset, rule)
                if (
                    result
                    and result.pattern_type == "any"
                    and can_beat(result, previous, rule)
                ):
                    if not breaks_power_group(subset):
                        return [c.id for c in subset]
                    consider(subset, result)
    # The common leading case avoids generating large wing combinations.
    if previous is None:
        for pattern in ("single", "pair", "any"):
            if (
                pattern not in rule.judging.allowed_patterns
                and rule.judging.mode != "manual_judge"
            ):
                continue
            for card in reversed(sort_cards(hand, rule.rank_order)):
                subset = (
                    [c for c in hand if c.kind == card.kind][:2]
                    if pattern == "pair"
                    else [card]
                )
                result = evaluate_play(subset, rule)
                if (
                    result
                    and result.pattern_type == pattern
                    and not breaks_power_group(subset)
                ):
                    return [c.id for c in subset]
    for cards in _candidate_plays(hand, rule, previous):
        result = evaluate_play(cards, rule)
        if result is None or (previous and not can_beat(result, previous, rule)):
            continue
        consider(cards, result)
    return best[1] if best else None
