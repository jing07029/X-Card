import json
import random

import pytest

from conftest import cards, load_rule, make_engine
from xcard.engine.game_engine import GameEngine, GameError
from xcard.engine.patterns import find_playable_hint
from xcard.models.cards import build_deck


def landlord_game():
    engine = make_engine()
    winner = engine.state.current_turn_player_id
    engine.bid(winner, 3)
    return engine, winner


def test_deal_bidding_and_instant_landlord():
    engine = make_engine()
    state = engine.state
    assert state.phase == "bidding"
    assert [len(p.hand) for p in state.players] == [17, 17, 17]
    assert len(state.bottom_cards) == 3 and not state.draw_pile
    assert not state.bottom_cards_revealed
    first = state.current_turn_player_id
    before = engine._player(first).hand[:]
    engine.bid(first, 3)
    assert state.phase == "playing" and state.current_turn_player_id == first
    assert engine._player(first).role == "landlord"
    assert len(engine._player(first).hand) == 20
    assert set(c.id for c in engine._player(first).hand) == {
        c.id for c in before + state.bottom_cards
    }
    assert state.bottom_cards_revealed and state.base_score == 3
    assert all(p.role == "peasant" for p in state.players if p.player_id != first)


def test_bid_rotation_highest_score_and_invalid_bids():
    engine = make_engine()
    first = engine.state.current_turn_player_id
    other = next(p.player_id for p in engine.state.players if p.player_id != first)
    with pytest.raises(GameError):
        engine.bid(other, 1)
    for invalid in (-1, 4, True, 1.5):
        with pytest.raises(GameError):
            engine.bid(first, invalid)
    engine.bid(first, 1)
    second = engine.state.current_turn_player_id
    with pytest.raises(GameError):
        engine.bid(second, 1)
    engine.bid(second, 2)
    engine.bid(engine.state.current_turn_player_id, 0)
    assert engine._player(second).role == "landlord"
    assert engine.state.current_turn_player_id == second
    assert engine.state.base_score == 2
    with pytest.raises(GameError):
        engine.bid(first, 3)


def test_all_pass_redeals_and_guarantees_termination():
    engine = make_engine()
    original = {p.player_id: [c.id for c in p.hand] for p in engine.state.players}
    for _ in range(3):
        engine.bid(engine.state.current_turn_player_id, 0)
    assert engine.state.phase == "bidding"
    assert engine.state.bidding_state.redeal_count == 1
    assert original != {
        p.player_id: [c.id for c in p.hand] for p in engine.state.players
    }
    bids = 3
    while engine.state.phase == "bidding":
        engine.bid(engine.state.current_turn_player_id, 0)
        bids += 1
        assert bids <= 15
    assert engine.state.bidding_state.redeal_count == 5
    assert (
        engine.state.current_turn_player_id
        == engine.state.bidding_state.first_bidder_id
    )
    assert sum(len(p.hand) for p in engine.state.players) == 54


def test_play_pass_trick_reset_and_action_atomicity():
    engine, landlord = landlord_game()
    state = engine.state
    with pytest.raises(GameError):
        engine.pass_turn(landlord)
    card = engine._player(landlord).hand[-1]
    before = engine._player(landlord).hand[:]
    for invalid in ([], [card.id, card.id], ["not-owned"]):
        with pytest.raises(GameError):
            engine.play_cards(landlord, invalid)
        assert engine._player(landlord).hand == before
    engine.play_cards(landlord, [card.id])
    with pytest.raises(GameError):
        engine.play_cards(landlord, [before[0].id])
    engine.pass_turn(state.current_turn_player_id)
    assert state.consecutive_passes == 1
    engine.pass_turn(state.current_turn_player_id)
    assert state.current_turn_player_id == landlord
    assert state.current_trick_play is None and state.consecutive_passes == 0
    assert not state.table_plays and state.discard_pile == [card]
    assert not any(p.passed for p in state.players)


def test_auto_rejects_bad_pattern_and_nonbeating():
    engine, leader = landlord_game()
    engine._player(leader).hand = cards("9 Q 2")
    with pytest.raises(GameError):
        engine.play_cards(leader, [c.id for c in engine._player(leader).hand[:2]])
    engine.play_cards(leader, [cards("9")[0].id])
    follower = engine.state.current_turn_player_id
    engine._player(follower).hand = cards("3 4 5")
    with pytest.raises(GameError):
        engine.play_cards(follower, [cards("3")[0].id])
    assert len(engine._player(follower).hand) == 3


def test_bomb_rocket_multiplier():
    engine, leader = landlord_game()
    engine._player(leader).hand = cards("3 3 3 3 5")
    engine.play_cards(
        leader, [c.id for c in engine._player(leader).hand if c.kind == "3"]
    )
    assert engine.state.multiplier == 2
    follower = engine.state.current_turn_player_id
    engine._player(follower).hand = cards("SJ BJ 7")
    engine.play_cards(
        follower, [c.id for c in engine._player(follower).hand if c.kind != "7"]
    )
    assert engine.state.multiplier == 4


@pytest.mark.parametrize("winning_role", ["peasant", "landlord"])
def test_team_victory(winning_role):
    engine, landlord = landlord_game()
    winner = next(p for p in engine.state.players if p.role == winning_role)
    winner.hand = cards("3")
    engine.state.current_turn_player_id = winner.player_id
    engine.play_cards(winner.player_id, [winner.hand[0].id])
    assert engine.state.phase == "finished"
    expected = [p.player_id for p in engine.state.players if p.role == winning_role]
    assert engine.state.winners == expected
    assert engine.state.current_turn_player_id is None
    assert engine.state.win_summary
    assert {p.player_id for p in engine.state.players if p.won} == set(expected)
    with pytest.raises(GameError):
        engine.pass_turn(landlord)


def test_private_snapshot_isolation_and_detachment():
    engine = make_engine()
    for viewer in (None, "spectator", "0", "1", "2"):
        snapshot = engine.to_snapshot(viewer)
        assert not snapshot["bottom_cards"]
        assert "draw_pile" not in snapshot
        for player in snapshot["players"]:
            assert ("hand" in player) == (player["player_id"] == viewer)
            assert player["hand_count"] == 17
        serialized = json.dumps(snapshot)
        for opponent in engine.state.players:
            if opponent.player_id != viewer:
                assert all(c.id not in serialized for c in opponent.hand)
    snapshot = engine.to_snapshot("0")
    snapshot["players"][0]["hand"].clear()
    snapshot["action_log"][0]["action"] = "changed"
    snapshot["rule"]["rank_order"].clear()
    assert len(engine.state.players[0].hand) == 17
    assert engine.state.action_log[0]["action"] == "deal"
    assert len(engine.rule.rank_order) == 15
    engine.bid(engine.state.current_turn_player_id, 3)
    assert len(engine.to_snapshot(None)["bottom_cards"]) == 3
    engine.state.phase = "finished"
    assert all("hand" in p for p in engine.to_snapshot(None)["players"])


@pytest.mark.parametrize("seed", [2, 7, 13])
def test_complete_unrigged_game_using_hints(seed):
    engine = GameEngine(load_rule("doudizhu"), rng=random.Random(seed))
    for index in range(3):
        engine.add_player(str(index), str(index))
    engine.start_game()
    engine.bid(engine.state.current_turn_player_id, 3)
    expected_ids = {c.id for c in build_deck()}
    for _ in range(500):
        state = engine.state
        actor = engine._player(state.current_turn_player_id)
        previous = (
            state.current_trick_play.evaluated if state.current_trick_play else None
        )
        hint = find_playable_hint(actor.hand, previous, engine.rule)
        if hint:
            engine.play_cards(actor.player_id, hint)
        else:
            engine.pass_turn(actor.player_id)
        physical = (
            [c for p in state.players for c in p.hand]
            + state.draw_pile
            + state.discard_pile
        )
        physical += [c for play in state.table_plays for c in play.cards]
        assert len(physical) == len({c.id for c in physical}) == 54
        assert {c.id for c in physical} == expected_ids
        if state.phase == "finished":
            break
    assert state.phase == "finished" and state.winners


def test_lobby_host_restart_and_rule_isolation():
    rule = load_rule("run_fast")
    engine = GameEngine(rule)
    rule.name = "edited"
    engine.add_player("host", "Host")
    with pytest.raises(GameError):
        engine.start_game()
    with pytest.raises(GameError):
        engine.add_player("host", "Duplicate")
    engine.add_player("guest", "Guest")
    with pytest.raises(GameError):
        engine.start_game("guest")
    engine.start_game("host")
    assert engine.state.phase == "playing" and len(engine.state.draw_pile) == 28
    assert engine.rule.name != "edited"
    with pytest.raises(GameError):
        engine.add_player("late", "Late")
    with pytest.raises(GameError):
        engine.restart_game("guest")
    engine.restart_game("host")
    assert engine.state.phase == "lobby" and not any(
        p.hand for p in engine.state.players
    )
    engine.start_game("host")


def test_empty_hand_last_standing_and_end_turn_draw():
    engine = make_engine("run_fast", 2)
    first = engine.state.players[0]
    first.hand = cards("3")
    engine.play_cards(first.player_id, [first.hand[0].id])
    assert engine.state.winners == [first.player_id]
    engine = make_engine("run_fast", 2, judging={"win_condition": "last_standing"})
    first = engine.state.players[0]
    first.hand = cards("3")
    engine.play_cards(first.player_id, [first.hand[0].id])
    assert first.eliminated and engine.state.winners == ["1"]
    engine = make_engine("run_fast", 2, dealing={"draw_on_turn_end": 1})
    first = engine.state.players[0]
    engine.play_cards("0", [first.hand[-1].id])
    assert len(first.hand) == 13 and len(engine.state.draw_pile) == 27


def test_last_standing_requires_all_active_players_to_pass_eliminated_leader():
    engine = make_engine("run_fast", 3, judging={"win_condition": "last_standing"})
    first = engine.state.players[0]
    first.hand = cards("3")
    engine.play_cards("0", [first.hand[0].id])
    assert first.eliminated and engine.state.phase == "playing"
    engine.pass_turn("1")
    assert engine.state.current_trick_play is not None
    engine.pass_turn("2")
    assert engine.state.current_trick_play is None
    assert engine.state.current_turn_player_id == "1"


def test_auto_deal_drawing_enforces_turn_even_with_default_anytime_flag():
    engine = make_engine("run_fast", 2, dealing={"allow_manual_draw": True})
    with pytest.raises(GameError):
        engine.draw_card("1")
    assert len(engine.draw_card("0")) == 1
