"""Version 1 declarative rules, validated before any game is created."""

from typing import Literal
from pydantic import BaseModel, ConfigDict, Field, model_validator
from xcard.models.cards import CARD_KINDS

DEFAULT_RANK_ORDER = [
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
    "A",
    "2",
    "SJ",
    "BJ",
]
PATTERN_TYPES = (
    "single",
    "pair",
    "triple",
    "triple_single",
    "triple_pair",
    "straight",
    "double_straight",
    "airplane",
    "airplane_single",
    "airplane_pair",
    "four_two_single",
    "four_two_pair",
    "bomb",
    "rocket",
    "any",
)


class SchemaModel(BaseModel):
    model_config = ConfigDict(extra="forbid")


class DealingConfig(SchemaModel):
    mode: Literal["auto_deal", "manual_draw"] = "auto_deal"
    initial_hand_size: int = Field(default=17, ge=0, le=54)
    bottom_cards_count: int = Field(default=0, ge=0, le=108)
    draw_limit_per_turn: int | None = Field(default=None, ge=0)
    allow_draw_anytime: bool = True
    allow_manual_draw: bool | None = None
    draw_on_turn_end: int = Field(default=0, ge=0, le=108)
    reshuffle_discard_when_empty: bool = True

    @model_validator(mode="after")
    def default_manual_draw(self) -> "DealingConfig":
        if self.allow_manual_draw is None:
            self.allow_manual_draw = self.mode == "manual_draw"
        return self


class BiddingConfig(SchemaModel):
    enabled: bool = False
    mode: Literal["landlord_score"] = "landlord_score"
    max_score: int = Field(default=3, ge=1, le=3)
    give_bottom_cards_to_winner: bool = True
    winner_leads_first: bool = True


class JudgingConfig(SchemaModel):
    mode: Literal["auto_judge", "manual_judge"] = "auto_judge"
    allowed_patterns: list[str] = Field(
        default_factory=lambda: list(PATTERN_TYPES[:-1])
    )
    straight_min_length: int = Field(default=5, ge=2, le=15)
    double_straight_min_pairs: int = Field(default=3, ge=2, le=15)
    straight_max_kind: str = "A"
    bomb_beats_non_bomb: bool = True
    rocket_beats_all: bool = True
    allow_pass_when_leading: bool = False
    win_condition: Literal[
        "team_empty_hand", "empty_hand", "last_standing", "manual_vote"
    ] = "empty_hand"
    manual_vote_verdicts: list[Literal["win", "eliminate"]] = Field(
        default_factory=lambda: ["win", "eliminate"]
    )
    manual_turn_free_play: bool = True
    turn_enforced: bool = True
    reveal_hands_on_finish: bool = True

    @model_validator(mode="after")
    def validate_patterns(self) -> "JudgingConfig":
        if not self.allowed_patterns or len(set(self.allowed_patterns)) != len(
            self.allowed_patterns
        ):
            raise ValueError("allowed_patterns must be nonempty and unique")
        if any(p not in PATTERN_TYPES for p in self.allowed_patterns):
            raise ValueError("Unknown allowed pattern")
        if self.straight_max_kind not in CARD_KINDS:
            raise ValueError("Unknown straight_max_kind")
        if len(set(self.manual_vote_verdicts)) != len(self.manual_vote_verdicts):
            raise ValueError("Vote verdicts must be unique")
        return self


class TimingConfig(SchemaModel):
    enabled: bool = False
    turn_seconds: int = Field(default=30, ge=5, le=300)
    bid_seconds: int = Field(default=15, ge=5, le=120)
    timeout_action: Literal["auto_pass_or_play", "auto_pass", "notify_only"] = "auto_pass_or_play"
    locked: bool = False


class RuleDefinition(SchemaModel):
    schema_version: str = "1.0"
    id: str | None = None
    name: str = Field(min_length=1, max_length=200)
    description: str = ""
    author: str = "Official"
    tags: list[str] = Field(default_factory=list)
    min_players: int = Field(ge=2, le=4)
    max_players: int = Field(ge=2, le=4)
    deck_count: int = Field(default=1, ge=1, le=2)
    include_jokers: bool = True
    rank_order: list[str] = Field(default_factory=lambda: list(DEFAULT_RANK_ORDER))
    dealing: DealingConfig = Field(default_factory=DealingConfig)
    bidding: BiddingConfig = Field(default_factory=BiddingConfig)
    judging: JudgingConfig = Field(default_factory=JudgingConfig)
    timing: TimingConfig = Field(default_factory=TimingConfig)

    @model_validator(mode="after")
    def validate_setup(self) -> "RuleDefinition":
        if self.min_players > self.max_players:
            raise ValueError("min_players must not exceed max_players")
        if len(self.rank_order) != len(set(self.rank_order)) or any(
            k not in CARD_KINDS for k in self.rank_order
        ):
            raise ValueError("rank_order must contain valid, unique card kinds")
        needed = set(CARD_KINDS if self.include_jokers else CARD_KINDS[:13])
        if not needed.issubset(self.rank_order):
            raise ValueError("rank_order must cover all kinds present in the deck")
        if self.judging.straight_max_kind not in self.rank_order:
            raise ValueError("straight_max_kind must be in rank_order")
        if (
            self.judging.mode == "auto_judge"
            and self.judging.win_condition == "manual_vote"
        ):
            raise ValueError("Auto judging cannot use manual voting")
        if (
            self.judging.mode == "manual_judge"
            and self.judging.win_condition != "manual_vote"
        ):
            raise ValueError("Manual judging requires manual voting")
        if self.bidding.enabled and self.dealing.mode != "auto_deal":
            raise ValueError("Bidding requires auto dealing")
        if self.judging.win_condition == "team_empty_hand" and not self.bidding.enabled:
            raise ValueError("Team victory requires bidding to assign teams")
        total = self.deck_count * (54 if self.include_jokers else 52)
        reserved = (
            self.dealing.bottom_cards_count if self.dealing.mode == "auto_deal" else 0
        )
        if self.dealing.initial_hand_size * self.max_players + reserved > total:
            raise ValueError(
                "Initial hands and bottom cards exceed deck size at max_players"
            )
        return self
