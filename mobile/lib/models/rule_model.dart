const kDefaultRanks = [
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
  'A',
  '2',
  'SJ',
  'BJ',
];
const kDefaultPatterns = [
  'single',
  'pair',
  'triple',
  'triple_single',
  'triple_pair',
  'straight',
  'double_straight',
  'airplane',
  'airplane_single',
  'airplane_pair',
  'four_two_single',
  'four_two_pair',
  'bomb',
  'rocket',
];

class DealingConfig {
  final String mode;
  final int initialHandSize;
  final int bottomCardsCount;
  final int? drawLimitPerTurn;
  final bool allowDrawAnytime;
  final bool allowManualDraw;
  final int drawOnTurnEnd;
  final bool reshuffleDiscardWhenEmpty;
  const DealingConfig({
    this.mode = 'auto_deal',
    this.initialHandSize = 17,
    this.bottomCardsCount = 0,
    this.drawLimitPerTurn,
    this.allowDrawAnytime = true,
    bool? allowManualDraw,
    this.drawOnTurnEnd = 0,
    this.reshuffleDiscardWhenEmpty = true,
  }) : allowManualDraw = allowManualDraw ?? (mode == 'manual_draw');
  factory DealingConfig.fromJson(Map<String, dynamic> json) => DealingConfig(
    mode: json['mode'] ?? 'auto_deal',
    initialHandSize: json['initial_hand_size'] ?? 17,
    bottomCardsCount: json['bottom_cards_count'] ?? 0,
    drawLimitPerTurn: json['draw_limit_per_turn'],
    allowDrawAnytime: json['allow_draw_anytime'] ?? true,
    allowManualDraw: json['allow_manual_draw'],
    drawOnTurnEnd: json['draw_on_turn_end'] ?? 0,
    reshuffleDiscardWhenEmpty: json['reshuffle_discard_when_empty'] ?? true,
  );
  Map<String, dynamic> toJson() => {
    'mode': mode,
    'initial_hand_size': initialHandSize,
    'bottom_cards_count': bottomCardsCount,
    'draw_limit_per_turn': drawLimitPerTurn,
    'allow_draw_anytime': allowDrawAnytime,
    'allow_manual_draw': allowManualDraw,
    'draw_on_turn_end': drawOnTurnEnd,
    'reshuffle_discard_when_empty': reshuffleDiscardWhenEmpty,
  };
}

class BiddingConfig {
  final bool enabled;
  final String mode;
  final int maxScore;
  final bool giveBottomCardsToWinner;
  final bool winnerLeadsFirst;
  const BiddingConfig({
    this.enabled = false,
    this.mode = 'landlord_score',
    this.maxScore = 3,
    this.giveBottomCardsToWinner = true,
    this.winnerLeadsFirst = true,
  });
  factory BiddingConfig.fromJson(Map<String, dynamic> json) => BiddingConfig(
    enabled: json['enabled'] ?? false,
    mode: json['mode'] ?? 'landlord_score',
    maxScore: json['max_score'] ?? 3,
    giveBottomCardsToWinner: json['give_bottom_cards_to_winner'] ?? true,
    winnerLeadsFirst: json['winner_leads_first'] ?? true,
  );
  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'mode': mode,
    'max_score': maxScore,
    'give_bottom_cards_to_winner': giveBottomCardsToWinner,
    'winner_leads_first': winnerLeadsFirst,
  };
}

class JudgingConfig {
  final String mode;
  final List<String> allowedPatterns;
  final int straightMinLength;
  final int doubleStraightMinPairs;
  final String straightMaxKind;
  final bool bombBeatsNonBomb;
  final bool rocketBeatsAll;
  final bool allowPassWhenLeading;
  final String winCondition;
  final List<String> manualVoteVerdicts;
  final bool manualTurnFreePlay;
  final bool turnEnforced;
  final bool revealHandsOnFinish;
  const JudgingConfig({
    this.mode = 'auto_judge',
    this.allowedPatterns = kDefaultPatterns,
    this.straightMinLength = 5,
    this.doubleStraightMinPairs = 3,
    this.straightMaxKind = 'A',
    this.bombBeatsNonBomb = true,
    this.rocketBeatsAll = true,
    this.allowPassWhenLeading = false,
    this.winCondition = 'empty_hand',
    this.manualVoteVerdicts = const ['win', 'eliminate'],
    this.manualTurnFreePlay = true,
    this.turnEnforced = true,
    this.revealHandsOnFinish = true,
  });
  factory JudgingConfig.fromJson(Map<String, dynamic> json) => JudgingConfig(
    mode: json['mode'] ?? 'auto_judge',
    allowedPatterns:
        (json['allowed_patterns'] as List?)?.cast<String>() ?? kDefaultPatterns,
    straightMinLength: json['straight_min_length'] ?? 5,
    doubleStraightMinPairs: json['double_straight_min_pairs'] ?? 3,
    straightMaxKind: json['straight_max_kind'] ?? 'A',
    bombBeatsNonBomb: json['bomb_beats_non_bomb'] ?? true,
    rocketBeatsAll: json['rocket_beats_all'] ?? true,
    allowPassWhenLeading: json['allow_pass_when_leading'] ?? false,
    winCondition: json['win_condition'] ?? 'empty_hand',
    manualVoteVerdicts:
        (json['manual_vote_verdicts'] as List?)?.cast<String>() ??
        const ['win', 'eliminate'],
    manualTurnFreePlay: json['manual_turn_free_play'] ?? true,
    turnEnforced: json['turn_enforced'] ?? true,
    revealHandsOnFinish: json['reveal_hands_on_finish'] ?? true,
  );
  Map<String, dynamic> toJson() => {
    'mode': mode,
    'allowed_patterns': List.of(allowedPatterns),
    'straight_min_length': straightMinLength,
    'double_straight_min_pairs': doubleStraightMinPairs,
    'straight_max_kind': straightMaxKind,
    'bomb_beats_non_bomb': bombBeatsNonBomb,
    'rocket_beats_all': rocketBeatsAll,
    'allow_pass_when_leading': allowPassWhenLeading,
    'win_condition': winCondition,
    'manual_vote_verdicts': List.of(manualVoteVerdicts),
    'manual_turn_free_play': manualTurnFreePlay,
    'turn_enforced': turnEnforced,
    'reveal_hands_on_finish': revealHandsOnFinish,
  };
}

class TimingConfig {
  final bool enabled;
  final int turnSeconds;
  final int bidSeconds;
  final String timeoutAction;
  final bool locked;
  const TimingConfig({
    this.enabled = false,
    this.turnSeconds = 30,
    this.bidSeconds = 15,
    this.timeoutAction = 'auto_pass_or_play',
    this.locked = false,
  });
  factory TimingConfig.fromJson(Map<String, dynamic> json) => TimingConfig(
    enabled: json['enabled'] ?? false,
    turnSeconds: json['turn_seconds'] ?? 30,
    bidSeconds: json['bid_seconds'] ?? 15,
    timeoutAction: json['timeout_action'] ?? 'auto_pass_or_play',
    locked: json['locked'] ?? false,
  );
  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'turn_seconds': turnSeconds,
    'bid_seconds': bidSeconds,
    'timeout_action': timeoutAction,
    'locked': locked,
  };
}

class RuleDefinition {
  final String schemaVersion;
  final String? id;
  final String name;
  final String description;
  final String author;
  final List<String> tags;
  final int minPlayers;
  final int maxPlayers;
  final int deckCount;
  final bool includeJokers;
  final List<String> rankOrder;
  final DealingConfig dealing;
  final BiddingConfig bidding;
  final JudgingConfig judging;
  final TimingConfig timing;
  const RuleDefinition({
    this.schemaVersion = '1.0',
    this.id,
    this.name = '',
    this.description = '',
    this.author = 'Official',
    this.tags = const [],
    this.minPlayers = 2,
    this.maxPlayers = 4,
    this.deckCount = 1,
    this.includeJokers = true,
    this.rankOrder = kDefaultRanks,
    this.dealing = const DealingConfig(),
    this.bidding = const BiddingConfig(),
    this.judging = const JudgingConfig(),
    this.timing = const TimingConfig(),
  });
  factory RuleDefinition.fromJson(Map<String, dynamic> json) => RuleDefinition(
    schemaVersion: json['schema_version'] ?? '1.0',
    id: json['id'],
    name: json['name'] ?? '',
    description: json['description'] ?? '',
    author: json['author'] ?? 'Official',
    tags: (json['tags'] as List?)?.cast<String>() ?? const [],
    minPlayers: json['min_players'] ?? 2,
    maxPlayers: json['max_players'] ?? 4,
    deckCount: json['deck_count'] ?? 1,
    includeJokers: json['include_jokers'] ?? true,
    rankOrder: (json['rank_order'] as List?)?.cast<String>() ?? kDefaultRanks,
    dealing: DealingConfig.fromJson(
      json['dealing'] ?? const <String, dynamic>{},
    ),
    bidding: BiddingConfig.fromJson(
      json['bidding'] ?? const <String, dynamic>{},
    ),
    judging: JudgingConfig.fromJson(
      json['judging'] ?? const <String, dynamic>{},
    ),
    timing: TimingConfig.fromJson(json['timing'] ?? const <String, dynamic>{}),
  );
  Map<String, dynamic> toJson() => {
    'schema_version': schemaVersion,
    'id': id,
    'name': name,
    'description': description,
    'author': author,
    'tags': List.of(tags),
    'min_players': minPlayers,
    'max_players': maxPlayers,
    'deck_count': deckCount,
    'include_jokers': includeJokers,
    'rank_order': List.of(rankOrder),
    'dealing': dealing.toJson(),
    'bidding': bidding.toJson(),
    'judging': judging.toJson(),
    'timing': timing.toJson(),
  };
}

class CommunityRuleEntry {
  final String id;
  final String name;
  final String author;
  final String description;
  final List<String> tags;
  final bool isOfficial;
  final int likes;
  final int downloads;
  final String dealingMode;
  final String judgingMode;
  final int minPlayers;
  final int maxPlayers;
  final RuleDefinition ruleDefinition;
  final String? authorProfileId;
  final String? createdAt;
  final String? updatedAt;
  const CommunityRuleEntry({
    this.id = '',
    this.name = '',
    this.author = '',
    this.description = '',
    this.tags = const [],
    this.isOfficial = false,
    this.likes = 0,
    this.downloads = 0,
    this.dealingMode = '',
    this.judgingMode = '',
    this.minPlayers = 0,
    this.maxPlayers = 0,
    this.ruleDefinition = const RuleDefinition(),
    this.authorProfileId,
    this.createdAt,
    this.updatedAt,
  });
  factory CommunityRuleEntry.fromJson(Map<String, dynamic> json) =>
      CommunityRuleEntry(
        id: json['id'] ?? '',
        name: json['name'] ?? '',
        author: json['author'] ?? '',
        description: json['description'] ?? '',
        tags: (json['tags'] as List?)?.cast<String>() ?? const [],
        isOfficial: json['is_official'] ?? false,
        likes: json['likes'] ?? 0,
        downloads: json['downloads'] ?? 0,
        dealingMode: json['dealing_mode'] ?? '',
        judgingMode: json['judging_mode'] ?? '',
        minPlayers: json['min_players'] ?? 0,
        maxPlayers: json['max_players'] ?? 0,
        ruleDefinition: RuleDefinition.fromJson(
          json['rule_definition'] ?? const <String, dynamic>{},
        ),
        authorProfileId: json['author_profile_id'],
        createdAt: json['created_at'],
        updatedAt: json['updated_at'],
      );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'author': author,
    'description': description,
    'tags': List.of(tags),
    'is_official': isOfficial,
    'likes': likes,
    'downloads': downloads,
    'dealing_mode': dealingMode,
    'judging_mode': judgingMode,
    'min_players': minPlayers,
    'max_players': maxPlayers,
    'rule_definition': ruleDefinition.toJson(),
    'author_profile_id': authorProfileId,
    'created_at': createdAt,
    'updated_at': updatedAt,
  };
}

Map<String, dynamic> defaultRuleJson() => const RuleDefinition(
  name: '我的新玩法',
  author: 'Anonymous',
  dealing: DealingConfig(initialHandSize: 13),
).toJson();
String timerLabel(RuleDefinition rule) => rule.timing.enabled
    ? "${rule.timing.locked ? '官方固定 ' : ''}${rule.timing.turnSeconds}s"
    : '不限时';
