"""Regression coverage for Phase 1 findings 1–7, 10, and 11."""

from copy import deepcopy

from pydantic import ValidationError
import pytest

from conftest import cards, load_rule, make_engine
from xcard.engine.game_engine import GameError
from xcard.engine.patterns import can_beat, evaluate_play, find_playable_hint
from xcard.models.rules import DealingConfig, JudgingConfig


@pytest.mark.parametrize("mode,expected", [("auto_deal", False), ("manual_draw", True)])
def test_manual_draw_defaults_and_explicit_overrides(mode, expected):
    assert DealingConfig(mode=mode).allow_manual_draw is expected
    assert (
        DealingConfig(mode=mode, allow_manual_draw=None).allow_manual_draw is expected
    )
    for value in (False, True):
        assert (
            DealingConfig(mode=mode, allow_manual_draw=value).allow_manual_draw is value
        )


@pytest.mark.parametrize("preset,count", [("doudizhu", 3), ("run_fast", 2)])
def test_auto_deal_rejects_draw_before_touching_any_pile(preset, count):
    engine = make_engine(preset, count)
    if engine.state.phase == "bidding":
        engine.bid(engine.state.current_turn_player_id, 3)
    for recycled in (False, True):
        if recycled:
            engine.state.draw_pile.clear()
            engine.state.discard_pile = cards("3 4 5")
        before = deepcopy(engine.state)
        rng_before = engine.rng.getstate()
        with pytest.raises(GameError, match="Manual drawing is disabled"):
            engine.draw_card(engine.state.current_turn_player_id)
        assert engine.state == before
        assert engine.rng.getstate() == rng_before


def test_custom_auto_deal_can_explicitly_allow_draws():
    engine = make_engine("run_fast", 2, dealing={"allow_manual_draw": True})
    assert len(engine.draw_card("0")) == 1
    sandbox = make_engine("free_sandbox", 2)
    assert len(sandbox.draw_card("1")) == 1


@pytest.mark.parametrize(
    "preset,expected",
    [
        ("doudizhu", True),
        ("run_fast", True),
        ("free_sandbox", False),
    ],
)
def test_presets_define_finish_reveal_policy(preset, expected):
    assert load_rule(preset).judging.reveal_hands_on_finish is expected
    assert JudgingConfig().reveal_hands_on_finish is True


@pytest.mark.parametrize("finished", [False, True])
@pytest.mark.parametrize("policy", [False, True])
@pytest.mark.parametrize("hand_revealed", [False, True])
@pytest.mark.parametrize("bottom_revealed", [False, True])
@pytest.mark.parametrize("viewer", ["0", None])
def test_snapshot_hand_and_bottom_visibility_policy(
    finished, policy, hand_revealed, bottom_revealed, viewer
):
    engine = make_engine("free_sandbox", 2, judging={"reveal_hands_on_finish": policy})
    engine.draw_card("0")
    engine.draw_card("1")
    engine._player("1").hand_revealed = hand_revealed
    engine.state.bottom_cards = cards("SJ BJ")
    engine.state.bottom_cards_revealed = bottom_revealed
    if finished:
        engine.propose_vote("0", "1", "win")
        assert engine.state.phase == "finished"
    snapshot = engine.to_snapshot(viewer)
    assert ("hand" in snapshot["players"][0]) == (
        viewer == "0" or (finished and policy)
    )
    assert ("hand" in snapshot["players"][1]) == (
        hand_revealed or (finished and policy)
    )
    assert bool(snapshot["bottom_cards"]) == (bottom_revealed or (finished and policy))


def test_draw_turn_restriction_applies_in_manual_free_play():
    engine = make_engine("free_sandbox", 3, dealing={"allow_draw_anytime": False})
    before = deepcopy(engine.state)
    with pytest.raises(GameError, match="It is another player's turn"):
        engine.draw_card("2")
    assert engine.state == before
    assert len(engine.draw_card("0")) == 1


@pytest.mark.parametrize("action", ["play", "pass"])
def test_out_of_turn_free_actions_preserve_current_turn_draw_budget(action):
    engine = make_engine(
        "free_sandbox",
        3,
        dealing={
            "draw_limit_per_turn": 1,
            "draw_on_turn_end": 1,
        },
    )
    engine.draw_card("0")
    engine.draw_card("2")
    current = engine._player("0")
    other = engine._player("2")
    pile_before = engine.state.draw_pile[:]
    other_draws = other.draws_this_turn
    if action == "play":
        engine.play_cards("2", [other.hand[0].id])
    else:
        engine.pass_turn("2")
    assert engine.state.current_turn_player_id == "0"
    assert current.draws_this_turn == 1
    assert other.draws_this_turn == other_draws
    assert engine.state.draw_pile == pile_before
    with pytest.raises(GameError, match="Draw limit exceeded"):
        engine.draw_card("0")
    engine._player("1").draws_this_turn = 1
    engine.pass_turn("0")
    assert engine.state.current_turn_player_id == "1"
    assert engine._player("1").draws_this_turn == 0


@pytest.mark.parametrize(
    "mode,condition",
    [
        ("auto_judge", "manual_vote"),
        ("manual_judge", "empty_hand"),
        ("manual_judge", "team_empty_hand"),
        ("manual_judge", "last_standing"),
    ],
)
def test_rejects_unreachable_judging_victory_combinations(mode, condition):
    with pytest.raises(ValidationError, match="judging|voting"):
        load_rule("doudizhu", judging={"mode": mode, "win_condition": condition})


def test_bidding_requires_auto_dealing():
    with pytest.raises(ValidationError, match="Bidding requires auto dealing"):
        load_rule("free_sandbox", bidding={"enabled": True})


def test_team_victory_requires_team_assignment():
    with pytest.raises(ValidationError, match="Team victory requires bidding"):
        load_rule("run_fast", judging={"win_condition": "team_empty_hand"})


def test_eliminated_host_can_deal_to_remaining_active_players():
    engine = make_engine("free_sandbox", 3)
    vote = engine.propose_vote("1", "0", "eliminate")
    engine.cast_vote("2", vote.id, "agree")
    assert engine._player("0").eliminated
    before = len(engine.state.draw_pile)
    assert engine.deal_round("0") == {"1": 1, "2": 1}
    assert not engine._player("0").hand
    assert len(engine.state.draw_pile) == before - 2
    with pytest.raises(GameError, match="Only the host"):
        engine.deal_round("1")
    engine.state.phase = "finished"
    with pytest.raises(GameError, match="playing phase"):
        engine.deal_round("0")
    auto = make_engine("run_fast", 2)
    with pytest.raises(GameError, match="manual draw mode"):
        auto.deal_round("0")


@pytest.mark.parametrize(
    "hand,previous,expected",
    [
        ("3 3 3 3 4", None, "4"),
        ("3 3 3 3", None, "3 3 3 3"),
        ("SJ BJ", None, "SJ BJ"),
        ("4 4 4 4 5", "3", "5"),
        ("4 4 4 4 5 5", "3 3", "5 5"),
        ("4 4 4 4 5 5 5", "3 3 3", "5 5 5"),
        ("SJ BJ", "2", "SJ BJ"),
        ("4 4 4 4", "3", "4 4 4 4"),
        ("5 5 5 3 3 3 3 7", "4 4 4 8", "5 5 5 7"),
    ],
)
def test_hints_preserve_held_bombs_and_rockets(hand, previous, expected):
    rule = load_rule("doudizhu")
    held = cards(hand)
    prev = evaluate_play(cards(previous), rule) if previous else None
    hint = find_playable_hint(held, prev, rule)
    chosen = [c for c in held if c.id in hint]
    assert sorted(c.kind for c in chosen) == sorted(expected.split())
    if prev:
        assert can_beat(evaluate_play(chosen, rule), prev, rule)


def test_any_response_hint_preserves_rocket_before_rank_priority():
    rule = load_rule("free_sandbox")
    held = cards("SJ BJ")
    previous = evaluate_play(cards("2"), rule)
    # A configured rocket is preferable to splitting it to answer an 'any' play.
    rule.judging.allowed_patterns.append("rocket")
    hint = find_playable_hint(held, previous, rule)
    assert set(hint) == {c.id for c in held}


def test_leading_pair_is_preferred_to_splitting_bomb():
    rule = load_rule("doudizhu", judging={"allowed_patterns": ["pair", "bomb"]})
    held = cards("3 3 3 3 4 4")
    hint = find_playable_hint(held, None, rule)
    assert [c.kind for c in held if c.id in hint] == ["4", "4"]
