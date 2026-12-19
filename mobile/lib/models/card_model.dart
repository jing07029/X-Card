const List<String> kCardKinds = [
  'A',
  '2',
  '3',
  '4',
  '5',
  '6',
  '7',
  '8',
  '9',
  '10',
  'J',
  'Q',
  'K',
  'SJ',
  'BJ',
];
const Map<String, String> kSuitSymbols = {
  'spades': '♠',
  'hearts': '♥',
  'clubs': '♣',
  'diamonds': '♦',
  'joker': '★',
};

class CardKindMeta {
  final String kind;
  final String labelZh;
  final String labelEn;
  final String label;
  final String zhLabel;
  final bool isJoker;
  final String defaultColor;
  final String defaultSuit;
  final String defaultSymbol;
  final Map<String, String> suitSymbols;
  final Map<String, String> suitColors;
  final String baseUrl;
  const CardKindMeta({
    this.kind = '',
    this.labelZh = '',
    this.labelEn = '',
    this.label = '',
    this.zhLabel = '',
    this.isJoker = false,
    this.defaultColor = '',
    this.defaultSuit = '',
    this.defaultSymbol = '',
    this.suitSymbols = const {},
    this.suitColors = const {},
    this.baseUrl = '',
  });
  factory CardKindMeta.fromJson(Map<String, dynamic> json) => CardKindMeta(
    kind: json['kind'] ?? '',
    labelZh: json['label_zh'] ?? '',
    labelEn: json['label_en'] ?? '',
    label: json['label'] ?? '',
    zhLabel: json['zh_label'] ?? '',
    isJoker: json['is_joker'] ?? false,
    defaultColor: json['default_color'] ?? '',
    defaultSuit: json['default_suit'] ?? '',
    defaultSymbol: json['default_symbol'] ?? '',
    suitSymbols:
        (json['suit_symbols'] as Map?)?.cast<String, String>() ?? const {},
    suitColors:
        (json['suit_colors'] as Map?)?.cast<String, String>() ?? const {},
    baseUrl: json['base_url'] ?? '',
  );
  Map<String, dynamic> toJson() => {
    'kind': kind,
    'label_zh': labelZh,
    'label_en': labelEn,
    'label': label,
    'zh_label': zhLabel,
    'is_joker': isJoker,
    'default_color': defaultColor,
    'default_suit': defaultSuit,
    'default_symbol': defaultSymbol,
    'suit_symbols': suitSymbols,
    'suit_colors': suitColors,
    'base_url': baseUrl,
  };
}

class PlayingCard {
  final String id;
  final int deckIndex;
  final String suit;
  final String kind;
  final String label;
  const PlayingCard({
    this.id = '',
    this.deckIndex = 0,
    this.suit = '',
    this.kind = '',
    this.label = '',
  });
  factory PlayingCard.fromJson(Map<String, dynamic> json) => PlayingCard(
    id: json['id'] ?? '',
    deckIndex: json['deck_index'] ?? 0,
    suit: json['suit'] ?? '',
    kind: json['kind'] ?? '',
    label: json['label'] ?? '',
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'deck_index': deckIndex,
    'suit': suit,
    'kind': kind,
    'label': label,
  };
}

class CardFacePack {
  final String id;
  final String name;
  final String author;
  final bool isBuiltin;
  final Map<String, String> faces;
  final String? createdAt;
  final String? updatedAt;
  const CardFacePack({
    this.id = '',
    this.name = '',
    this.author = '',
    this.isBuiltin = false,
    this.faces = const {},
    this.createdAt,
    this.updatedAt,
  });
  factory CardFacePack.fromJson(Map<String, dynamic> json) => CardFacePack(
    id: json['id'] ?? '',
    name: json['name'] ?? '',
    author: json['author'] ?? '',
    isBuiltin: json['is_builtin'] ?? false,
    faces: (json['faces'] as Map?)?.cast<String, String>() ?? const {},
    createdAt: json['created_at'],
    updatedAt: json['updated_at'],
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'author': author,
    'is_builtin': isBuiltin,
    'faces': faces,
    'created_at': createdAt,
    'updated_at': updatedAt,
  };
}
