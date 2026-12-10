from itertools import combinations
import random

from pydantic import ValidationError
import pytest

from conftest import cards, load_rule
from xcard.engine.patterns import can_beat, evaluate_play, find_playable_hint
from xcard.models.cards import (
    CARD_KINDS,
    CARD_KIND_META,
    SUITS,
    SUIT_SYMBOLS,
    Card,
    build_deck,
    sort_cards,
)
from xcard.models.rules import RuleDefinition


@pytest.mark.parametrize(
    "count,jokers,total",
    [(1, True, 54), (1, False, 52), (2, True, 108), (2, False, 104)],
)
def test_deck_identity(count, jokers, total):
    deck = build_deck(count, jokers)
    assert len(deck) == len({c.id for c in deck}) == total
    assert set(c.kind for c in deck) == set(CARD_KINDS if jokers else CARD_KINDS[:13])
    assert {c.deck_index for c in deck} == set(range(count))
    for card in deck:
        assert card.id == f"d{card.deck_index}_{card.suit}_{card.kind}"
        assert (card.suit == "joker") == (card.kind in ("SJ", "BJ"))


def test_metadata_and_sort(rule):
    assert CARD_KINDS == (
        "A",
        "2",
        "3",
        "4",
        "5",
        "6",
        "7",
        "8",
        "9",
        "10",
        "J",
        "Q",
        "K",
        "SJ",
        "BJ",
    )
    assert tuple(CARD_KIND_META) == CARD_KINDS
    assert tuple(SUIT_SYMBOLS.values()) == ("♠", "♥", "♣", "♦", "★")
    assert all(
        m["label_zh"] and m["label_en"] and m["suit_colors"]
        for m in CARD_KIND_META.values()
    )
    sample = cards("A A A A 3 BJ 2")
    ordered = sort_cards(sample, rule.rank_order)
    assert [c.kind for c in ordered] == ["BJ", "2", "A", "A", "A", "A", "3"]
    assert [c.suit for c in ordered if c.kind == "A"] == list(SUITS[:4])
    assert sort_cards(sample[::-1], rule.rank_order) == ordered


@pytest.mark.parametrize(
    "kinds,pattern,main",
    [
        ("SJ BJ", "rocket", "BJ"),
        ("7 7 7 7", "bomb", "7"),
        ("3", "single", "3"),
        ("4 4", "pair", "4"),
        ("5 5 5", "triple", "5"),
        ("6 6 6 9", "triple_single", "6"),
        ("6 6 6 9 9", "triple_pair", "6"),
        ("3 4 5 6 7", "straight", "7"),
        ("3 3 4 4 5 5", "double_straight", "5"),
        ("3 3 3 4 4 4", "airplane", "4"),
        ("3 3 3 4 4 4 7 8", "airplane_single", "4"),
        ("3 3 3 4 4 4 7 7 8 8", "airplane_pair", "4"),
        ("3 3 3 3 7 8", "four_two_single", "3"),
        ("3 3 3 3 7 7 8 8", "four_two_pair", "3"),
        ("3 3 3 4 4 4 7 7", "airplane_single", "4"),
        ("3 3 3 4 4 4 5 5 5 7 7 7", "airplane_single", "5"),
        ("3 3 3 4 4 4 5 5 5 6 6 6", "airplane", "6"),
        ("3 3 3 3 7 7", "four_two_single", "3"),
    ],
)
def test_all_patterns(rule, kinds, pattern, main):
    hand = cards(kinds)
    result = evaluate_play(hand, rule)
    assert result is not None
    assert (result.pattern_type, result.main_rank, result.length) == (
        pattern,
        rule.rank_order.index(main),
        len(hand),
    )
    random.Random(3).shuffle(hand)
    assert evaluate_play(hand, rule).main_rank == result.main_rank


@pytest.mark.parametrize(
    "kinds",
    [
        "",
        "3 4",
        "3 3 4",
        "3 4 5 6",
        "J Q K A 2",
        "Q K A 2 SJ",
        "10 J Q K A 2 SJ BJ",
        "K K A A 2 2",
        "A A A 2 2 2",
        "3 3 3 4 4 4 4 5",
        "3 3 3 4 4 4 7 7 7 7",
        "3 3 3 3 7 7 7 7",
        "3 3 3 3 3",
    ],
)
def test_invalid_patterns(rule, kinds):
    assert evaluate_play(cards(kinds), rule) is None


def test_duplicate_ids_and_bomb_not_triple_single(rule):
    card = cards("3")[0]
    assert evaluate_play([card, card], rule) is None
    only = load_rule("doudizhu", judging={"allowed_patterns": ["triple_single"]})
    assert evaluate_play(cards("3 3 3 3"), only) is None
    assert evaluate_play(cards("3 3 3 3"), rule).pattern_type == "bomb"


def test_configurable_sequences_and_any(rule):
    custom = load_rule(
        "doudizhu",
        judging={
            "straight_min_length": 3,
            "double_straight_min_pairs": 2,
            "straight_max_kind": "2",
        },
    )
    assert evaluate_play(cards("K A 2"), custom).pattern_type == "straight"
    assert evaluate_play(cards("A A 2 2"), custom).pattern_type == "double_straight"
    assert evaluate_play(cards("A A A 2 2 2"), custom).pattern_type == "airplane"
    custom = load_rule("doudizhu", judging={"allowed_patterns": ["airplane_single"]})
    # Four triples admit a clean three-core + three singles interpretation.
    assert evaluate_play(
        cards("3 3 3 4 4 4 5 5 5 6 6 6"), custom
    ).main_rank == rule.rank_order.index("6")
    sandbox = load_rule("free_sandbox")
    assert evaluate_play(cards("3 9 Q SJ"), sandbox).pattern_type == "any"
    assert evaluate_play([], sandbox) is None


def test_two_deck_exact_four_and_wings():
    rule = load_rule("doudizhu", deck_count=2)
    assert evaluate_play(cards("3 3 3 3"), rule).pattern_type == "bomb"
    assert evaluate_play(cards("3 3 3 3 3 3 3 3"), rule) is None
    assert evaluate_play(cards("SJ BJ"), rule).pattern_type == "rocket"
    assert evaluate_play(cards("SJ SJ BJ BJ"), rule) is None
    assert evaluate_play(cards("SJ SJ"), rule).pattern_type == "pair"


def test_comparison(rule):
    def ev(s):
        return evaluate_play(cards(s), rule)

    assert can_beat(ev("4"), ev("3"), rule)
    assert not can_beat(ev("3"), ev("3"), rule)
    assert not can_beat(ev("4 4"), ev("3"), rule)
    assert not can_beat(ev("4 5 6 7 8 9"), ev("3 4 5 6 7"), rule)
    assert can_beat(ev("3 3 3 3"), ev("2"), rule)
    assert can_beat(ev("4 4 4 4"), ev("3 3 3 3"), rule)
    assert can_beat(ev("SJ BJ"), ev("2 2 2 2"), rule)
    assert not can_beat(ev("2 2 2 2"), ev("SJ BJ"), rule)
    assert not can_beat(ev("SJ BJ"), ev("SJ BJ"), rule)
    custom = load_rule(
        "doudizhu", judging={"bomb_beats_non_bomb": False, "rocket_beats_all": False}
    )
    assert not can_beat(ev("3 3 3 3"), ev("2"), custom)
    assert not can_beat(ev("SJ BJ"), ev("2 2 2 2"), custom)


@pytest.mark.parametrize(
    "previous,response",
    [
        ("3", "4"),
        ("3 3", "4 4"),
        ("3 3 3", "4 4 4"),
        ("3 3 3 7", "4 4 4 8"),
        ("3 3 3 7 7", "4 4 4 8 8"),
        ("3 4 5 6 7", "4 5 6 7 8"),
        ("3 3 4 4 5 5", "4 4 5 5 6 6"),
        ("3 3 3 4 4 4", "4 4 4 5 5 5"),
        ("3 3 3 4 4 4 8 9", "4 4 4 5 5 5 9 10"),
        ("3 3 3 4 4 4 8 8 9 9", "4 4 4 5 5 5 9 9 10 10"),
        ("3 3 3 3 7 8", "4 4 4 4 8 9"),
        ("3 3 3 3 7 7 8 8", "4 4 4 4 8 8 9 9"),
        ("3 3 3 3", "4 4 4 4"),
        ("2 2 2 2", "SJ BJ"),
    ],
)
def test_hints_for_every_response(rule, previous, response):
    hand = cards(response)
    prev = evaluate_play(cards(previous), rule)
    hint = find_playable_hint(hand, prev, rule)
    assert hint and len(hint) == len(set(hint))
    chosen = [c for c in hand if c.id in hint]
    assert can_beat(evaluate_play(chosen, rule), prev, rule)


def test_hints_smallest_and_impossible(rule):
    hand = cards("3 4 7 7 7 7 SJ BJ")
    hint = find_playable_hint(hand, None, rule)
    assert [c.kind for c in hand if c.id in hint] == ["3"]
    prev = evaluate_play(cards("3"), rule)
    hint = find_playable_hint(hand, prev, rule)
    assert [c.kind for c in hand if c.id in hint] == ["4"]
    assert (
        find_playable_hint(cards("3 4"), evaluate_play(cards("2"), rule), rule) is None
    )
    assert find_playable_hint([], None, rule) is None
    pair_only = load_rule("doudizhu", judging={"allowed_patterns": ["pair"]})
    assert len(find_playable_hint(cards("3 4 4"), None, pair_only)) == 2


def test_hints_against_small_exhaustive_search(rule):
    rng = random.Random(19)
    for _ in range(15):
        hand = rng.sample(build_deck(), 8)
        prev = evaluate_play(
            cards(rng.choice(["3", "7 7", "8 8 8", "9 10 J Q K"])), rule
        )
        legal = []
        for size in range(1, len(hand) + 1):
            for subset in combinations(hand, size):
                result = evaluate_play(list(subset), rule)
                if result and can_beat(result, prev, rule):
                    legal.append(result)
        hint = find_playable_hint(hand, prev, rule)
        assert bool(hint) == bool(legal)


def test_generic_any_hint_skips_specific_pattern_interpretations():
    rule = load_rule(
        "run_fast", judging={"allowed_patterns": ["bomb", "triple_single", "any"]}
    )
    previous = evaluate_play(cards("3 3 4 4"), rule)
    assert previous.pattern_type == "any"
    hand = cards("3 3 3 4 5")
    hint = find_playable_hint(hand, previous, rule)
    result = evaluate_play([c for c in hand if c.id in hint], rule)
    assert result.pattern_type == "any" and can_beat(result, previous, rule)


@pytest.mark.parametrize(
    "updates",
    [
        {"min_players": 4, "max_players": 3},
        {"max_players": 5},
        {"deck_count": 3},
        {"rank_order": ["3"]},
        {"rank_order": [*CARD_KINDS, "3"]},
        {"rank_order": [*CARD_KINDS[:-1], "INVALID"]},
        {"dealing": {"initial_hand_size": 18}},
        {"dealing": {"bottom_cards_count": -1}},
        {"dealing": {"draw_limit_per_turn": -1}},
        {"judging": {"allowed_patterns": ["unknown"]}},
        {"judging": {"straight_max_kind": "unknown"}},
        {"judging": {"allowed_patterns": ["pair", "pair"]}},
    ],
)
def test_schema_rejects_invalid_setup(updates):
    with pytest.raises(ValidationError):
        load_rule("doudizhu", **updates)


def test_schema_defaults_are_independent():
    first = RuleDefinition(name="A", min_players=2, max_players=3)
    second = RuleDefinition(name="B", min_players=2, max_players=3)
    first.tags.append("custom")
    first.rank_order.reverse()
    assert not second.tags and second.rank_order[0] == "3"
    plain = load_rule(
        "run_fast", include_jokers=False, rank_order=list(CARD_KINDS[:13])
    )
    assert len(build_deck(plain.deck_count, plain.include_jokers)) == 52
    for invalid in (0, 3, -1, True):
        with pytest.raises(ValueError):
            build_deck(invalid)
    with pytest.raises(ValidationError):
        Card(id="x", deck_index=0, kind="SJ", suit="hearts", label="bad")
