import json

import pytest

from conftest import cards, make_engine
from xcard.engine.game_engine import GameError


def sandbox(count=3, **updates):
    return make_engine("free_sandbox", count, **updates)


def test_manual_draw_round_host_and_reshuffle():
    engine = sandbox()
    assert engine.state.phase == "playing"
    assert all(not p.hand for p in engine.state.players)
    assert len(engine.state.draw_pile) == 54
    drawn = engine.draw_card("2", 3)
    assert len(drawn) == len(engine._player("2").hand) == 3
    with pytest.raises(GameError):
        engine.deal_round("1")
    result = engine.deal_round("0")
    assert result == {"0": 1, "1": 1, "2": 1}
    assert len(engine.state.draw_pile) == 48
    engine.state.draw_pile = []
    engine.state.discard_pile = cards("3 4 5")
    drawn = engine.draw_card("1", 4)
    assert len(drawn) == 3 and not engine.state.discard_pile
    assert engine.draw_card("1") == []


def test_draw_limits_turns_and_no_reshuffle():
    engine = sandbox(
        dealing={"draw_limit_per_turn": 2, "allow_draw_anytime": False},
        judging={"turn_enforced": True},
    )
    with pytest.raises(GameError):
        engine.draw_card("1")
    engine.draw_card("0", 2)
    with pytest.raises(GameError):
        engine.draw_card("0")
    for invalid in (0, -1, 109, True, 1.5):
        with pytest.raises(GameError):
            engine.draw_card("0", invalid)
    engine.pass_turn("0")
    engine.draw_card("1", 2)
    engine.pass_turn("1")
    engine.pass_turn("2")
    assert engine._player("0").draws_this_turn == 0
    engine.draw_card("0")
    other = sandbox(dealing={"reshuffle_discard_when_empty": False})
    other.state.draw_pile = []
    other.state.discard_pile = cards("3")
    assert other.draw_card("0") == [] and len(other.state.discard_pile) == 1
    blocked = sandbox(dealing={"draw_limit_per_turn": 0})
    with pytest.raises(GameError):
        blocked.draw_card("0")


def test_manual_free_play_reveal_clear_and_no_auto_win():
    engine = sandbox()
    player = engine._player("2")
    player.hand = cards("3 9 Q SJ")
    engine.toggle_reveal_hand("2", True)
    assert "hand" in engine.to_snapshot("0")["players"][2]
    engine.toggle_reveal_hand("2")
    assert "hand" not in engine.to_snapshot("0")["players"][2]
    engine.play_cards("2", [c.id for c in player.hand])
    assert not player.hand and engine.state.phase == "playing"
    assert engine.state.table_plays[0].evaluated.pattern_type == "any"
    assert engine.state.multiplier == 1
    engine.pass_turn("1")
    engine.clear_table("0")
    assert not engine.state.table_plays and engine.state.current_trick_play is None
    assert len(engine.state.discard_pile) == 4
    # Manual judging accepts any nonempty owned subset even without 'any'.
    engine = sandbox(judging={"allowed_patterns": ["single"]})
    engine._player("1").hand = cards("3 8 J")
    engine.play_cards("1", [c.id for c in engine._player("1").hand])
    assert engine.state.phase == "playing"


def test_manual_turn_enforcement_flags():
    for judging in ({"turn_enforced": True}, {"manual_turn_free_play": False}):
        engine = sandbox(judging=judging)
        engine.draw_card("1")
        with pytest.raises(GameError):
            engine.play_cards("1", [engine._player("1").hand[0].id])
        with pytest.raises(GameError):
            engine.pass_turn("1")


@pytest.mark.parametrize("count", [2, 3, 4])
@pytest.mark.parametrize("self_nominated", [False, True])
@pytest.mark.parametrize("verdict", ["win", "eliminate"])
def test_unanimous_other_players(count, self_nominated, verdict):
    engine = sandbox(count)
    target = "1"
    proposer = target if self_nominated else "0"
    vote = engine.propose_vote(proposer, target, verdict, "table agreement")
    expected = [str(index) for index in range(count) if str(index) != target]
    assert vote.eligible_voters == expected
    assert vote.votes == ({} if self_nominated else {"0": "agree"})
    for voter in expected:
        if voter == proposer:
            continue
        assert engine.state.active_vote is vote
        engine.cast_vote(voter, vote.id, "agree")
    assert vote.status == "passed" and engine.state.active_vote is None
    if verdict == "win":
        assert engine.state.phase == "finished" and engine.state.winners == [target]
        assert engine._player(target).won and engine.state.win_summary
    else:
        assert engine.state.phase == "playing" and not engine.state.winners
        assert engine._player(target).eliminated
        for action in (
            lambda: engine.draw_card(target),
            lambda: engine.play_cards(target, []),
            lambda: engine.pass_turn(target),
        ):
            with pytest.raises(GameError):
                action()


def test_elimination_advances_turn_and_eliminated_players_still_vote():
    engine = sandbox(4)
    vote = engine.propose_vote("1", "0", "eliminate")
    engine.cast_vote("2", vote.id, "agree")
    engine.cast_vote("3", vote.id, "agree")
    assert engine.state.current_turn_player_id == "1"
    assert not engine.state.winners
    vote = engine.propose_vote("1", "2", "win")
    assert "0" in vote.eligible_voters
    engine.cast_vote("3", vote.id, "agree")
    assert engine.state.phase == "playing"
    engine.cast_vote("0", vote.id, "agree")
    assert engine.state.winners == ["2"]


@pytest.mark.parametrize("count", [3, 4])
def test_any_disagreement_rejects_immediately(count):
    engine = sandbox(count)
    vote = engine.propose_vote("0", "1", "win")
    engine.cast_vote("2", vote.id, "disagree")
    assert vote.status == "rejected" and engine.state.active_vote is None
    assert engine.state.phase == "playing" and not engine.state.winners
    assert engine.state.action_log[-1]["vote"]["status"] == "rejected"
    with pytest.raises(GameError):
        engine.cast_vote("0", vote.id, "agree")
    assert engine.propose_vote("0", "1", "win").id != vote.id


def test_vote_validation_cancel_and_changed_vote():
    engine = sandbox(4)
    for proposer, target, verdict in (
        ("outsider", "1", "win"),
        ("0", "outsider", "win"),
        ("0", "1", "other"),
    ):
        with pytest.raises(GameError):
            engine.propose_vote(proposer, target, verdict)
    vote = engine.propose_vote("2", "1", "win")
    with pytest.raises(GameError):
        engine.propose_vote("0", "3", "eliminate")
    for voter, vote_id, decision in (
        ("1", vote.id, "agree"),
        ("outsider", vote.id, "agree"),
        ("0", "bad", "agree"),
        ("0", vote.id, "maybe"),
    ):
        with pytest.raises(GameError):
            engine.cast_vote(voter, vote_id, decision)
    with pytest.raises(GameError):
        engine.cancel_vote("3", vote.id)
    engine.cancel_vote("0", vote.id)
    assert vote.status == "cancelled" and engine.state.active_vote is None
    vote = engine.propose_vote("2", "1", "win")
    engine.cast_vote("2", vote.id, "disagree")
    assert vote.status == "rejected"
    vote = engine.propose_vote("2", "1", "win")
    engine.cancel_vote("2", vote.id)
    engine._player("1").eliminated = True
    with pytest.raises(GameError):
        engine.propose_vote("0", "1", "eliminate")


def test_vote_mode_phase_and_verdict_restrictions():
    engine = make_engine()
    with pytest.raises(GameError):
        engine.propose_vote("0", "1", "win")
    engine.bid(engine.state.current_turn_player_id, 3)
    for action in (
        lambda: engine.propose_vote("0", "1", "win"),
        lambda: engine.clear_table("0"),
        lambda: engine.toggle_reveal_hand("0"),
    ):
        with pytest.raises(GameError):
            action()
    engine = sandbox(2, judging={"manual_vote_verdicts": ["win"]})
    with pytest.raises(GameError):
        engine.propose_vote("0", "1", "eliminate")
    engine.propose_vote("0", "1", "win")
    with pytest.raises(GameError):
        engine.propose_vote("0", "1", "win")


def test_draw_snapshot_has_no_hidden_card_ids():
    engine = sandbox()
    engine.draw_card("1", 5)
    hidden = engine._player("1").hand
    public = json.dumps(engine.to_snapshot("0"))
    assert all(card.id not in public for card in hidden)
    assert all(card.id in json.dumps(engine.to_snapshot("1")) for card in hidden)
