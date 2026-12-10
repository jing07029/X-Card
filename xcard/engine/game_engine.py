"""Transport-independent round state and validated player actions.

GameError is the boundary for rejected actions. No rejected action removes
cards or partially applies votes. The caller supplies authenticated player IDs;
host authority for deal/restart is checked here, never inferred from a socket.
"""

from dataclasses import asdict, dataclass, field
from copy import deepcopy
import random
from typing import Literal
from uuid import uuid4

from xcard.models.cards import Card, build_deck, sort_cards
from xcard.models.rules import RuleDefinition
from xcard.engine.patterns import EvaluatedPlay, can_beat, evaluate_play, find_playable_hint


class GameError(ValueError):
    """An action cannot be applied to the current round."""


@dataclass
class PlayerState:
    player_id: str
    nickname: str
    seat_index: int
    hand: list[Card] = field(default_factory=list)
    role: Literal["landlord", "peasant", "player"] = "player"
    eliminated: bool = False
    won: bool = False
    hand_revealed: bool = False
    draws_this_turn: int = 0
    passed: bool = False
    card_face_pack_id: str = "base"


@dataclass
class PlayRecord:
    player_id: str
    cards: list[Card]
    evaluated: EvaluatedPlay

    def to_dict(self) -> dict:
        return {
            "player_id": self.player_id,
            "cards": [c.model_dump() for c in self.cards],
            "evaluated": self.evaluated.to_dict(),
        }


@dataclass
class BiddingState:
    first_bidder_id: str
    current_bidder_id: str | None
    highest_score: int = 0
    highest_bidder_id: str | None = None
    bids: dict[str, int] = field(default_factory=dict)
    redeal_count: int = 0


@dataclass
class VoteState:
    id: str
    proposer_id: str
    target_player_id: str
    verdict: Literal["win", "eliminate"]
    reason: str
    eligible_voters: list[str]
    votes: dict[str, str] = field(default_factory=dict)
    status: Literal["open", "passed", "rejected", "cancelled"] = "open"


@dataclass
class GameState:
    phase: Literal["lobby", "bidding", "playing", "finished"] = "lobby"
    players: list[PlayerState] = field(default_factory=list)
    draw_pile: list[Card] = field(default_factory=list)
    discard_pile: list[Card] = field(default_factory=list)
    bottom_cards: list[Card] = field(default_factory=list)
    bottom_cards_revealed: bool = False
    table_plays: list[PlayRecord] = field(default_factory=list)
    current_trick_play: PlayRecord | None = None
    current_turn_player_id: str | None = None
    consecutive_passes: int = 0
    multiplier: int = 1
    base_score: int = 1
    bidding_state: BiddingState | None = None
    active_vote: VoteState | None = None
    winners: list[str] = field(default_factory=list)
    win_summary: str = ""
    action_log: list[dict] = field(default_factory=list)


class GameEngine:
    def __init__(
        self,
        rule: RuleDefinition,
        players: list[PlayerState] | None = None,
        *,
        host_player_id: str | None = None,
        rng: random.Random | None = None,
    ):
        # Isolate the engine from later edits to a rule editor's mutable model.
        self.rule = RuleDefinition.model_validate(rule.model_dump())
        self.state = GameState()
        self.rng = rng if rng is not None else random.Random()
        self.host_player_id = host_player_id
        for player in players or []:
            self.add_player(player.player_id, player.nickname, player.card_face_pack_id)
        if self.host_player_id is None and self.state.players:
            self.host_player_id = self.state.players[0].player_id

    def add_player(
        self, player_id: str, nickname: str, card_face_pack_id: str = "base"
    ) -> PlayerState:
        if self.state.phase != "lobby":
            raise GameError("Players can only join in the lobby")
        if not player_id or any(p.player_id == player_id for p in self.state.players):
            raise GameError("Player ID must be nonempty and unique")
        if len(self.state.players) >= self.rule.max_players:
            raise GameError("Table is full")
        player = PlayerState(
            player_id,
            nickname,
            len(self.state.players),
            card_face_pack_id=card_face_pack_id,
        )
        self.state.players.append(player)
        if self.host_player_id is None:
            self.host_player_id = player_id
        return player

    def _player(self, player_id: str) -> PlayerState:
        for player in self.state.players:
            if player.player_id == player_id:
                return player
        raise GameError("Unknown seated player")

    def _log(self, action: str, **data: object) -> None:
        self.state.action_log.append({"action": action, **data})

    def _host(self, actor: str | None) -> None:
        if actor is not None and actor != self.host_player_id:
            raise GameError("Only the host can perform this action")

    def start_game(self, actor_player_id: str | None = None) -> None:
        self._host(actor_player_id)
        if self.state.phase != "lobby":
            raise GameError("Game has already started")
        if (
            not self.rule.min_players
            <= len(self.state.players)
            <= self.rule.max_players
        ):
            raise GameError("Player count is outside the rule limits")
        self._deal(0)

    def restart_game(self, actor_player_id: str) -> None:
        self._host(actor_player_id)
        players = self.state.players
        self.state = GameState(players=players)
        for player in players:
            player.hand.clear()
            player.role = "player"
            player.eliminated = player.won = player.hand_revealed = player.passed = (
                False
            )
            player.draws_this_turn = 0

    def _deal(self, redeal_count: int) -> None:
        state = self.state
        deck = build_deck(self.rule.deck_count, self.rule.include_jokers)
        self.rng.shuffle(deck)
        state.draw_pile = deck
        state.discard_pile.clear()
        state.bottom_cards.clear()
        state.bottom_cards_revealed = False
        state.table_plays.clear()
        state.current_trick_play = None
        state.consecutive_passes = 0
        state.multiplier = state.base_score = 1
        state.active_vote = None
        state.winners.clear()
        state.win_summary = ""
        for player in state.players:
            player.hand.clear()
            player.role = "player"
            player.eliminated = player.won = player.hand_revealed = player.passed = (
                False
            )
            player.draws_this_turn = 0
        for _ in range(self.rule.dealing.initial_hand_size):
            for player in state.players:
                player.hand.append(deck.pop())
        for player in state.players:
            player.hand = sort_cards(player.hand, self.rule.rank_order)
        if self.rule.dealing.mode == "auto_deal":
            state.bottom_cards = [
                deck.pop() for _ in range(self.rule.dealing.bottom_cards_count)
            ]
        state.current_turn_player_id = state.players[0].player_id
        state.bidding_state = None
        self._log("deal", redeal_count=redeal_count)
        if self.rule.bidding.enabled and self.rule.dealing.mode == "auto_deal":
            first = self.rng.choice(state.players).player_id
            state.phase = "bidding"
            state.bidding_state = BiddingState(first, first, redeal_count=redeal_count)
            state.current_turn_player_id = first
            if redeal_count >= 5:
                self._assign_landlord(first, 1)
        else:
            state.phase = "playing"

    def bid(self, player_id: str, score: int) -> None:
        state, bidding = self.state, self.state.bidding_state
        if state.phase != "bidding" or bidding is None:
            raise GameError("Bidding is not open")
        self._player(player_id)
        if player_id != bidding.current_bidder_id:
            raise GameError("It is another player's bid")
        if (
            isinstance(score, bool)
            or not isinstance(score, int)
            or score < 0
            or score > self.rule.bidding.max_score
            or (score != 0 and score <= bidding.highest_score)
        ):
            raise GameError("Bid must be zero or higher than the current score")
        bidding.bids[player_id] = score
        self._log("bid", player_id=player_id, score=score)
        if score > bidding.highest_score:
            bidding.highest_score, bidding.highest_bidder_id = score, player_id
        if score == self.rule.bidding.max_score:
            self._assign_landlord(player_id, score)
        elif len(bidding.bids) == len(state.players):
            if bidding.highest_bidder_id:
                self._assign_landlord(bidding.highest_bidder_id, bidding.highest_score)
            else:
                self._deal(bidding.redeal_count + 1)
        else:
            bidding.current_bidder_id = self._next_player_id(player_id)
            state.current_turn_player_id = bidding.current_bidder_id

    def _assign_landlord(self, winner_id: str, score: int) -> None:
        state = self.state
        for player in state.players:
            player.role = "landlord" if player.player_id == winner_id else "peasant"
        if self.rule.bidding.give_bottom_cards_to_winner:
            winner = self._player(winner_id)
            winner.hand = sort_cards(
                winner.hand + state.bottom_cards, self.rule.rank_order
            )
        state.bottom_cards_revealed = True
        state.base_score = score
        state.phase = "playing"
        if state.bidding_state:
            state.bidding_state.highest_bidder_id = winner_id
            state.bidding_state.highest_score = score
            state.bidding_state.current_bidder_id = None
        state.current_turn_player_id = (
            winner_id
            if self.rule.bidding.winner_leads_first
            else state.players[0].player_id
        )
        self._log("landlord", player_id=winner_id, score=score)

    def _next_player_id(self, player_id: str) -> str | None:
        players = sorted(self.state.players, key=lambda p: p.seat_index)
        index = next(i for i, p in enumerate(players) if p.player_id == player_id)
        for offset in range(1, len(players) + 1):
            player = players[(index + offset) % len(players)]
            if not player.eliminated:
                return player.player_id
        return None

    def _playing_player(self, player_id: str) -> PlayerState:
        if self.state.phase != "playing":
            raise GameError("Round is not in playing phase")
        player = self._player(player_id)
        if player.eliminated:
            raise GameError("Eliminated players cannot play or draw")
        return player

    def _enforce_turn(self, player_id: str) -> None:
        judging = self.rule.judging
        enforce = (
            judging.mode == "auto_judge"
            or judging.turn_enforced
            or not judging.manual_turn_free_play
        )
        if enforce and player_id != self.state.current_turn_player_id:
            raise GameError("It is another player's turn")

    def _manual(self) -> None:
        if self.rule.judging.mode != "manual_judge" or self.state.phase != "playing":
            raise GameError("Action requires manual judging during play")

    def _advance_turn(self, player_id: str) -> None:
        self.state.current_turn_player_id = self._next_player_id(player_id)
        if self.state.current_turn_player_id:
            self._player(self.state.current_turn_player_id).draws_this_turn = 0

    def _end_turn(self, player: PlayerState) -> None:
        # Out-of-turn free actions do not end the current player's turn.
        if player.player_id != self.state.current_turn_player_id:
            return
        if self.rule.dealing.draw_on_turn_end and not player.eliminated:
            self._draw_into(player, self.rule.dealing.draw_on_turn_end)
        self._advance_turn(player.player_id)

    def play_cards(self, player_id: str, card_ids: list[str]) -> PlayRecord:
        player = self._playing_player(player_id)
        self._enforce_turn(player_id)
        if not card_ids or len(card_ids) != len(set(card_ids)):
            raise GameError("Select a nonempty, unique set of card IDs")
        owned = {c.id: c for c in player.hand}
        if any(card_id not in owned for card_id in card_ids):
            raise GameError("Selected cards are not in your hand")
        cards = [owned[card_id] for card_id in card_ids]
        result = evaluate_play(cards, self.rule)
        manual = self.rule.judging.mode == "manual_judge"
        if result is None:
            raise GameError("Cards do not form an allowed pattern")
        previous = self.state.current_trick_play
        if (
            not manual
            and previous
            and not can_beat(result, previous.evaluated, self.rule)
        ):
            raise GameError("Play does not beat the current trick")
        selected = set(card_ids)
        player.hand = [c for c in player.hand if c.id not in selected]
        record = PlayRecord(player_id, cards, result)
        self.state.table_plays.append(record)
        self.state.current_trick_play = record
        self.state.consecutive_passes = 0
        for seated in self.state.players:
            seated.passed = False
        if not manual and result.pattern_type in ("bomb", "rocket"):
            self.state.multiplier *= 2
        self._log(
            "play",
            player_id=player_id,
            card_ids=card_ids[:],
            pattern=result.pattern_type,
        )
        if not manual:
            self._check_auto_win(player)
        if self.state.phase == "playing":
            self._end_turn(player)
        return record

    def _check_auto_win(self, player: PlayerState) -> None:
        condition = self.rule.judging.win_condition
        if condition == "manual_vote":
            return
        if condition == "last_standing":
            if not player.hand:
                player.eliminated = True
            remaining = [p.player_id for p in self.state.players if not p.eliminated]
            if len(remaining) == 1:
                self._finish(remaining, "Last standing")
        elif not player.hand:
            winners = [player.player_id]
            if condition == "team_empty_hand" and player.role in (
                "landlord",
                "peasant",
            ):
                winners = [
                    p.player_id for p in self.state.players if p.role == player.role
                ]
            self._finish(winners, f"{player.nickname} emptied their hand")

    def _finish(self, winners: list[str], summary: str) -> None:
        self.state.winners = winners[:]
        for player in self.state.players:
            player.won = player.player_id in winners
        self.state.phase = "finished"
        self.state.current_turn_player_id = None
        self.state.win_summary = summary
        self._log("finish", winners=winners[:], summary=summary)

    def _collect_table(self) -> None:
        for play in self.state.table_plays:
            self.state.discard_pile.extend(play.cards)
        self.state.table_plays.clear()
        self.state.current_trick_play = None
        self.state.consecutive_passes = 0
        for player in self.state.players:
            player.passed = False

    def pass_turn(self, player_id: str) -> None:
        player = self._playing_player(player_id)
        self._enforce_turn(player_id)
        manual = self.rule.judging.mode == "manual_judge"
        if (
            not manual
            and self.state.current_trick_play is None
            and not self.rule.judging.allow_pass_when_leading
        ):
            raise GameError("The leading player cannot pass")
        player.passed = True
        self.state.consecutive_passes += 1
        self._log("pass", player_id=player_id)
        leader = self.state.current_trick_play
        other_count = (
            sum(
                not p.eliminated and p.player_id != leader.player_id
                for p in self.state.players
            )
            if leader
            else 0
        )
        self._end_turn(player)
        if not manual and leader and self.state.consecutive_passes >= other_count:
            leader_id = leader.player_id
            self._collect_table()
            self.state.current_turn_player_id = (
                self._next_player_id(leader_id)
                if self._player(leader_id).eliminated
                else leader_id
            )

    def handle_timeout(self, expected_player_id: str | None = None) -> dict | None:
        """Apply one timeout synchronously; the room server owns scheduling."""
        state, judging, timing = self.state, self.rule.judging, self.rule.timing
        current_id = state.current_turn_player_id
        if (state.phase not in ("bidding", "playing") or not timing.enabled
                or current_id is None
                or (expected_player_id is not None and expected_player_id != current_id)
                or (state.phase == "playing" and judging.mode == "manual_judge"
                    and not judging.turn_enforced and judging.manual_turn_free_play)):
            return None

        def notice() -> dict:
            self._log("timeout_notice", player_id=current_id)
            return {"kind": "timeout_notice", "player_id": current_id}

        if timing.timeout_action == "notify_only":
            return notice()
        if state.phase == "bidding":
            self.bid(current_id, 0)
            return {"kind": "auto_bid", "player_id": current_id, "score": 0}
        can_pass = (state.current_trick_play is not None
                    or judging.allow_pass_when_leading or judging.mode == "manual_judge")
        if can_pass:
            self.pass_turn(current_id)
            return {"kind": "auto_pass", "player_id": current_id}
        if timing.timeout_action == "auto_pass":
            # A mandatory lead cannot safely be passed. Notify once and retain it.
            return notice()
        player = self._player(current_id)
        card_ids = find_playable_hint(player.hand, None, self.rule)
        if not card_ids and player.hand:
            card_ids = [player.hand[-1].id]
        if card_ids:
            try:
                self.play_cards(current_id, card_ids)
            except GameError:
                # Custom rules may disallow singles and offer no legal lead.
                return notice()
            return {"kind": "auto_play", "player_id": current_id, "card_ids": card_ids}
        return notice()

    def _draw_into(self, player: PlayerState, count: int) -> list[Card]:
        drawn = []
        for _ in range(count):
            if not self.state.draw_pile:
                if (
                    self.rule.dealing.reshuffle_discard_when_empty
                    and self.state.discard_pile
                ):
                    self.state.draw_pile = self.state.discard_pile[:]
                    self.state.discard_pile.clear()
                    self.rng.shuffle(self.state.draw_pile)
                else:
                    break
            drawn.append(self.state.draw_pile.pop())
        player.hand = sort_cards(player.hand + drawn, self.rule.rank_order)
        player.draws_this_turn += len(drawn)
        return drawn

    def draw_card(self, player_id: str, count: int = 1) -> list[Card]:
        player = self._playing_player(player_id)
        if not self.rule.dealing.allow_manual_draw:
            raise GameError("Manual drawing is disabled")
        if (
            isinstance(count, bool)
            or not isinstance(count, int)
            or not 1 <= count <= 108
        ):
            raise GameError("Draw count must be between 1 and 108")
        if (
            not self.rule.dealing.allow_draw_anytime
            and player_id != self.state.current_turn_player_id
        ):
            raise GameError("It is another player's turn")
        if self.rule.dealing.mode == "auto_deal":
            self._enforce_turn(player_id)
        limit = self.rule.dealing.draw_limit_per_turn
        if limit is not None and player.draws_this_turn + count > limit:
            raise GameError("Draw limit exceeded")
        drawn = self._draw_into(player, count)
        self._log("draw", player_id=player_id, count=len(drawn))
        return drawn

    def deal_round(self, actor_player_id: str) -> dict[str, int]:
        self._host(actor_player_id)
        if self.state.phase != "playing":
            raise GameError("Round is not in playing phase")
        if self.rule.dealing.mode != "manual_draw":
            raise GameError("Round dealing requires manual draw mode")
        result = {
            p.player_id: len(self._draw_into(p, 1))
            for p in sorted(self.state.players, key=lambda p: p.seat_index)
            if not p.eliminated
        }
        self._log("deal_round", counts=result.copy())
        return result

    def clear_table(self, player_id: str) -> None:
        self._manual()
        self._playing_player(player_id)
        self._collect_table()
        self._log("clear_table", player_id=player_id)

    def toggle_reveal_hand(self, player_id: str, revealed: bool | None = None) -> None:
        self._manual()
        player = self._player(player_id)
        player.hand_revealed = (
            not player.hand_revealed if revealed is None else revealed
        )
        self._log("reveal_hand", player_id=player_id, revealed=player.hand_revealed)

    def propose_vote(
        self, proposer_id: str, target_player_id: str, verdict: str, reason: str = ""
    ) -> VoteState:
        self._manual()
        self._player(proposer_id)
        target = self._player(target_player_id)
        if self.state.active_vote is not None:
            raise GameError("A vote is already open")
        if verdict not in self.rule.judging.manual_vote_verdicts:
            raise GameError("Verdict is not enabled")
        if verdict == "eliminate" and target.eliminated:
            raise GameError("Target is already eliminated")
        eligible = [
            p.player_id for p in self.state.players if p.player_id != target_player_id
        ]
        if not eligible:
            raise GameError("At least one other voter is required")
        vote = VoteState(
            uuid4().hex, proposer_id, target_player_id, verdict, reason, eligible
        )
        if proposer_id in eligible:
            vote.votes[proposer_id] = "agree"
        self.state.active_vote = vote
        self._log("propose_vote", vote=asdict(vote))
        self._resolve_vote()
        return vote

    def cast_vote(self, voter_id: str, vote_id: str, decision: str) -> None:
        self._manual()
        vote = self.state.active_vote
        if vote is None or vote.id != vote_id:
            raise GameError("Vote is not open")
        if voter_id not in vote.eligible_voters or decision not in (
            "agree",
            "disagree",
        ):
            raise GameError("Invalid voter or decision")
        vote.votes[voter_id] = decision
        self._log("cast_vote", vote_id=vote_id, voter_id=voter_id, decision=decision)
        self._resolve_vote()

    def _resolve_vote(self) -> None:
        vote = self.state.active_vote
        if vote is None:
            return
        if "disagree" in vote.votes.values():
            vote.status = "rejected"
        elif all(vote.votes.get(voter) == "agree" for voter in vote.eligible_voters):
            vote.status = "passed"
            target = self._player(vote.target_player_id)
            if vote.verdict == "win":
                self._finish(
                    [target.player_id], f"{target.nickname} won by unanimous vote"
                )
            else:
                target.eliminated = True
                if self.state.current_turn_player_id == target.player_id:
                    self._advance_turn(target.player_id)
        else:
            return
        self._log("vote_resolved", vote=asdict(vote))
        self.state.active_vote = None

    def cancel_vote(self, actor_player_id: str, vote_id: str) -> None:
        self._manual()
        vote = self.state.active_vote
        if vote is None or vote.id != vote_id:
            raise GameError("Vote is not open")
        if actor_player_id not in (vote.proposer_id, self.host_player_id):
            raise GameError("Only the proposer or host may cancel")
        vote.status = "cancelled"
        self._log("vote_resolved", vote=asdict(vote))
        self.state.active_vote = None

    def to_snapshot(self, viewer_player_id: str | None) -> dict:
        """Build detached JSON-ready state; no draw-pile or concealed hand leaks."""
        state = self.state
        players = []
        for player in state.players:
            data = {key: value for key, value in vars(player).items() if key != "hand"}
            data["hand_count"] = len(player.hand)
            if (
                player.player_id == viewer_player_id
                or player.hand_revealed
                or (
                    state.phase == "finished"
                    and self.rule.judging.reveal_hands_on_finish
                )
            ):
                data["hand"] = [c.model_dump() for c in player.hand]
            players.append(data)
        return {
            "phase": state.phase,
            "players": players,
            "host_player_id": self.host_player_id,
            "rule": self.rule.model_dump(),
            "draw_pile_count": len(state.draw_pile),
            "discard_pile_count": len(state.discard_pile),
            "bottom_cards_count": len(state.bottom_cards),
            "bottom_cards_revealed": state.bottom_cards_revealed,
            "bottom_cards": [c.model_dump() for c in state.bottom_cards]
            if state.bottom_cards_revealed
            or (state.phase == "finished" and self.rule.judging.reveal_hands_on_finish)
            else [],
            "table_plays": [p.to_dict() for p in state.table_plays],
            "current_trick_play": state.current_trick_play.to_dict()
            if state.current_trick_play
            else None,
            "current_turn_player_id": state.current_turn_player_id,
            "consecutive_passes": state.consecutive_passes,
            "multiplier": state.multiplier,
            "base_score": state.base_score,
            "bidding_state": asdict(state.bidding_state)
            if state.bidding_state
            else None,
            "active_vote": asdict(state.active_vote) if state.active_vote else None,
            "winners": state.winners[:],
            "win_summary": state.win_summary,
            "action_log": deepcopy(state.action_log),
        }
