"""Canonical identities, artwork metadata, and stable display ordering."""

from pydantic import BaseModel, ConfigDict, Field, model_validator

CARD_KINDS = (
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
SUITS = ("spades", "hearts", "clubs", "diamonds", "joker")
SUIT_SYMBOLS = dict(zip(SUITS, ("♠", "♥", "♣", "♦", "★")))
SUIT_COLORS = {
    "spades": "#14243b",
    "hearts": "#b6253b",
    "clubs": "#14243b",
    "diamonds": "#b6253b",
    "joker": "#14243b",
}
_NAMES = {
    "A": ("尖", "Ace"),
    "2": ("二", "Two"),
    "3": ("三", "Three"),
    "4": ("四", "Four"),
    "5": ("五", "Five"),
    "6": ("六", "Six"),
    "7": ("七", "Seven"),
    "8": ("八", "Eight"),
    "9": ("九", "Nine"),
    "10": ("十", "Ten"),
    "J": ("杰克", "Jack"),
    "Q": ("王后", "Queen"),
    "K": ("国王", "King"),
    "SJ": ("小王", "Small Joker"),
    "BJ": ("大王", "Big Joker"),
}
CARD_KIND_META = {
    kind: {
        "kind": kind,
        "label_zh": _NAMES.get(kind, (kind, kind))[0],
        "label_en": _NAMES.get(kind, (kind, kind))[1],
        "is_joker": kind in ("SJ", "BJ"),
        "default_color": "#b6253b" if kind == "BJ" else "#14243b",
        "default_suit": "joker" if kind in ("SJ", "BJ") else "spades",
        "default_symbol": "★" if kind in ("SJ", "BJ") else "♠",
        "suit_symbols": dict(SUIT_SYMBOLS),
        "suit_colors": {
            **SUIT_COLORS,
            "joker": "#b6253b" if kind == "BJ" else "#14243b",
        },
        "base_url": f"/static/assets/base_deck/{kind}.svg",
    }
    for kind in CARD_KINDS
}


class Card(BaseModel):
    model_config = ConfigDict(frozen=True, extra="forbid")
    id: str = Field(min_length=1)
    deck_index: int = Field(ge=0)
    suit: str
    kind: str
    label: str

    @model_validator(mode="after")
    def valid_identity(self) -> "Card":
        if self.kind not in CARD_KINDS or self.suit not in SUITS:
            raise ValueError("Unknown card kind or suit")
        if (self.kind in ("SJ", "BJ")) != (self.suit == "joker"):
            raise ValueError("Only SJ and BJ use the joker suit")
        return self


def build_deck(deck_count: int = 1, include_jokers: bool = True) -> list[Card]:
    if (
        isinstance(deck_count, bool)
        or not isinstance(deck_count, int)
        or not 1 <= deck_count <= 2
    ):
        raise ValueError("deck_count must be 1 or 2")
    cards = []
    for deck in range(deck_count):
        for suit in SUITS[:4]:
            for kind in CARD_KINDS[:13]:
                cards.append(
                    Card(
                        id=f"d{deck}_{suit}_{kind}",
                        deck_index=deck,
                        suit=suit,
                        kind=kind,
                        label=f"{SUIT_SYMBOLS[suit]}{kind}",
                    )
                )
        if include_jokers:
            for kind in CARD_KINDS[13:]:
                cards.append(
                    Card(
                        id=f"d{deck}_joker_{kind}",
                        deck_index=deck,
                        suit="joker",
                        kind=kind,
                        label=CARD_KIND_META[kind]["label_zh"],
                    )
                )
    return cards


def sort_cards(cards: list[Card], rank_order: list[str]) -> list[Card]:
    """Highest rank first, then spades/hearts/clubs/diamonds, deck, ID."""
    ranks = {kind: i for i, kind in enumerate(rank_order)}
    return sorted(
        cards, key=lambda c: (-ranks[c.kind], SUITS.index(c.suit), c.deck_index, c.id)
    )
