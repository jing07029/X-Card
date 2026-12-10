"""Deterministic rule and card fixtures shared across engine tests."""

from collections import Counter
from pathlib import Path
import random

import pytest

from xcard.engine.game_engine import GameEngine
from xcard.models.cards import build_deck
from xcard.models.rules import RuleDefinition

ROOT = Path(__file__).resolve().parents[1]


def load_rule(name: str, **updates) -> RuleDefinition:
    rule = RuleDefinition.model_validate_json(
        (ROOT / "presets" / "rules" / f"{name}.json").read_text(encoding="utf-8")
    )
    data = rule.model_dump()
    for key, value in updates.items():
        if isinstance(value, dict):
            data[key].update(value)
        else:
            data[key] = value
    return RuleDefinition.model_validate(data)


def cards(kinds: str | list[str]):
    kinds = kinds.split() if isinstance(kinds, str) else kinds
    available = build_deck(2)
    wanted = Counter(kinds)
    result = []
    for card in available:
        if wanted[card.kind]:
            result.append(card)
            wanted[card.kind] -= 1
    assert not any(wanted.values()), "Fixture requested too many copies"
    return result


def make_engine(name: str = "doudizhu", count: int = 3, **updates) -> GameEngine:
    engine = GameEngine(load_rule(name, **updates), rng=random.Random(12))
    for index in range(count):
        engine.add_player(str(index), f"Player {index}")
    engine.start_game("0")
    return engine


@pytest.fixture
def rule():
    return load_rule("doudizhu")
