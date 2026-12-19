import 'card_model.dart';
import 'rule_model.dart';

class RoomSummary {
  final String roomCode;
  final String? ruleId;
  final String ruleName;
  final int playerCount;
  final int maxPlayers;
  final String phase;
  final String dealingMode;
  final String judgingMode;
  const RoomSummary({
    this.roomCode = '',
    this.ruleId,
    this.ruleName = '',
    this.playerCount = 0,
    this.maxPlayers = 0,
    this.phase = 'lobby',
    this.dealingMode = '',
    this.judgingMode = '',
  });
  factory RoomSummary.fromJson(Map<String, dynamic> json) => RoomSummary(
    roomCode: json['room_code'] ?? '',
    ruleId: json['rule_id'],
    ruleName: json['rule_name'] ?? '',
    playerCount: json['player_count'] ?? 0,
    maxPlayers: json['max_players'] ?? 0,
    phase: json['phase'] ?? 'lobby',
    dealingMode: json['dealing_mode'] ?? '',
    judgingMode: json['judging_mode'] ?? '',
  );
  Map<String, dynamic> toJson() => {
    'room_code': roomCode,
    'rule_id': ruleId,
    'rule_name': ruleName,
    'player_count': playerCount,
    'max_players': maxPlayers,
    'phase': phase,
    'dealing_mode': dealingMode,
    'judging_mode': judgingMode,
  };
}

class EvaluatedPlay {
  final String patternType;
  final int mainRank;
  final int length;
  final List<String> cardIds;
  const EvaluatedPlay({
    this.patternType = '',
    this.mainRank = 0,
    this.length = 0,
    this.cardIds = const [],
  });
  factory EvaluatedPlay.fromJson(Map<String, dynamic> json) => EvaluatedPlay(
    patternType: json['pattern_type'] ?? '',
    mainRank: json['main_rank'] ?? 0,
    length: json['length'] ?? 0,
    cardIds: (json['card_ids'] as List?)?.cast<String>() ?? const [],
  );
  Map<String, dynamic> toJson() => {
    'pattern_type': patternType,
    'main_rank': mainRank,
    'length': length,
    'card_ids': List.of(cardIds),
  };
}

class PlayRecord {
  final String playerId;
  final List<PlayingCard> cards;
  final EvaluatedPlay evaluated;
  const PlayRecord({
    this.playerId = '',
    this.cards = const [],
    this.evaluated = const EvaluatedPlay(),
  });
  factory PlayRecord.fromJson(Map<String, dynamic> json) => PlayRecord(
    playerId: json['player_id'] ?? '',
    cards:
        (json['cards'] as List?)
            ?.map((item) => PlayingCard.fromJson(item))
            .toList() ??
        const [],
    evaluated: EvaluatedPlay.fromJson(
      json['evaluated'] ?? const <String, dynamic>{},
    ),
  );
  Map<String, dynamic> toJson() => {
    'player_id': playerId,
    'cards': cards.map((item) => item.toJson()).toList(),
    'evaluated': evaluated.toJson(),
  };
}

class BiddingState {
  final String firstBidderId;
  final String? currentBidderId;
  final int highestScore;
  final String? highestBidderId;
  final Map<String, int> bids;
  final int redealCount;
  const BiddingState({
    this.firstBidderId = '',
    this.currentBidderId,
    this.highestScore = 0,
    this.highestBidderId,
    this.bids = const {},
    this.redealCount = 0,
  });
  factory BiddingState.fromJson(Map<String, dynamic> json) => BiddingState(
    firstBidderId: json['first_bidder_id'] ?? '',
    currentBidderId: json['current_bidder_id'],
    highestScore: json['highest_score'] ?? 0,
    highestBidderId: json['highest_bidder_id'],
    bids: (json['bids'] as Map?)?.cast<String, int>() ?? const {},
    redealCount: json['redeal_count'] ?? 0,
  );
  Map<String, dynamic> toJson() => {
    'first_bidder_id': firstBidderId,
    'current_bidder_id': currentBidderId,
    'highest_score': highestScore,
    'highest_bidder_id': highestBidderId,
    'bids': bids,
    'redeal_count': redealCount,
  };
}

class VoteState {
  final String id;
  final String proposerId;
  final String targetPlayerId;
  final String verdict;
  final String reason;
  final List<String> eligibleVoters;
  final Map<String, String> votes;
  final String status;
  const VoteState({
    this.id = '',
    this.proposerId = '',
    this.targetPlayerId = '',
    this.verdict = '',
    this.reason = '',
    this.eligibleVoters = const [],
    this.votes = const {},
    this.status = 'open',
  });
  factory VoteState.fromJson(Map<String, dynamic> json) => VoteState(
    id: json['id'] ?? '',
    proposerId: json['proposer_id'] ?? '',
    targetPlayerId: json['target_player_id'] ?? '',
    verdict: json['verdict'] ?? '',
    reason: json['reason'] ?? '',
    eligibleVoters:
        (json['eligible_voters'] as List?)?.cast<String>() ?? const [],
    votes: (json['votes'] as Map?)?.cast<String, String>() ?? const {},
    status: json['status'] ?? 'open',
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'proposer_id': proposerId,
    'target_player_id': targetPlayerId,
    'verdict': verdict,
    'reason': reason,
    'eligible_voters': List.of(eligibleVoters),
    'votes': votes,
    'status': status,
  };
}

class ChatMessage {
  final String id;
  final String playerId;
  final String nickname;
  final String text;
  final String timestamp;
  const ChatMessage({
    this.id = '',
    this.playerId = '',
    this.nickname = '',
    this.text = '',
    this.timestamp = '',
  });
  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
    id: json['id'] ?? '',
    playerId: json['player_id'] ?? '',
    nickname: json['nickname'] ?? '',
    text: json['text'] ?? '',
    timestamp: json['timestamp'] ?? '',
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'player_id': playerId,
    'nickname': nickname,
    'text': text,
    'timestamp': timestamp,
  };
}

class RoomPlayer {
  final String playerId;
  final String nickname;
  final int seatIndex;
  final String role;
  final bool ready;
  final bool connected;
  final bool eliminated;
  final bool won;
  final bool handRevealed;
  final bool passed;
  final int drawsThisTurn;
  final int handCount;
  final List<PlayingCard>? hand;
  final String cardFacePackId;
  final String cardFacePackName;
  final Map<String, String> cardFaceFaces;
  final String? profileId;
  final String? avatarUrl;
  final String title;
  const RoomPlayer({
    this.playerId = '',
    this.nickname = '',
    this.seatIndex = 0,
    this.role = 'player',
    this.ready = false,
    this.connected = false,
    this.eliminated = false,
    this.won = false,
    this.handRevealed = false,
    this.passed = false,
    this.drawsThisTurn = 0,
    this.handCount = 0,
    this.hand,
    this.cardFacePackId = 'base',
    this.cardFacePackName = '',
    this.cardFaceFaces = const {},
    this.profileId,
    this.avatarUrl,
    this.title = '',
  });
  factory RoomPlayer.fromJson(Map<String, dynamic> json) => RoomPlayer(
    playerId: json['player_id'] ?? '',
    nickname: json['nickname'] ?? '',
    seatIndex: json['seat_index'] ?? 0,
    role: json['role'] ?? 'player',
    ready: json['ready'] ?? false,
    connected: json['connected'] ?? false,
    eliminated: json['eliminated'] ?? false,
    won: json['won'] ?? false,
    handRevealed: json['hand_revealed'] ?? false,
    passed: json['passed'] ?? false,
    drawsThisTurn: json['draws_this_turn'] ?? 0,
    handCount: json['hand_count'] ?? 0,
    hand: (json['hand'] as List?)
        ?.map((item) => PlayingCard.fromJson(item))
        .toList(),
    cardFacePackId: json['card_face_pack_id'] ?? 'base',
    cardFacePackName: json['card_face_pack_name'] ?? '',
    cardFaceFaces:
        (json['card_face_faces'] as Map?)?.cast<String, String>() ?? const {},
    profileId: json['profile_id'],
    avatarUrl: json['avatar_url'],
    title: json['title'] ?? '',
  );
  Map<String, dynamic> toJson() => {
    'player_id': playerId,
    'nickname': nickname,
    'seat_index': seatIndex,
    'role': role,
    'ready': ready,
    'connected': connected,
    'eliminated': eliminated,
    'won': won,
    'hand_revealed': handRevealed,
    'passed': passed,
    'draws_this_turn': drawsThisTurn,
    'hand_count': handCount,
    if (hand != null) 'hand': hand!.map((item) => item.toJson()).toList(),
    'card_face_pack_id': cardFacePackId,
    'card_face_pack_name': cardFacePackName,
    'card_face_faces': cardFaceFaces,
    'profile_id': profileId,
    'avatar_url': avatarUrl,
    'title': title,
  };
}

class RoomState {
  final String? matchId;
  final String roomCode;
  final String? ruleId;
  final String ruleName;
  final int playerCount;
  final int maxPlayers;
  final String phase;
  final String dealingMode;
  final String judgingMode;
  final int minPlayers;
  final List<RoomPlayer> players;
  final String hostPlayerId;
  final RuleDefinition rule;
  final int drawPileCount;
  final int discardPileCount;
  final int bottomCardsCount;
  final bool bottomCardsRevealed;
  final List<PlayingCard> bottomCards;
  final List<PlayRecord> tablePlays;
  final PlayRecord? currentTrickPlay;
  final String? currentTurnPlayerId;
  final int consecutivePasses;
  final int multiplier;
  final int baseScore;
  final BiddingState? biddingState;
  final VoteState? activeVote;
  final List<String> winners;
  final String winSummary;
  final List<Map<String, dynamic>> actionLog;
  final double? serverNow;
  final double? turnDeadlineAt;
  final int? turnDurationSeconds;
  final List<ChatMessage> chatHistory;
  const RoomState({
    this.matchId,
    this.roomCode = '',
    this.ruleId,
    this.ruleName = '',
    this.playerCount = 0,
    this.maxPlayers = 0,
    this.phase = 'lobby',
    this.dealingMode = '',
    this.judgingMode = '',
    this.minPlayers = 0,
    this.players = const [],
    this.hostPlayerId = '',
    this.rule = const RuleDefinition(),
    this.drawPileCount = 0,
    this.discardPileCount = 0,
    this.bottomCardsCount = 0,
    this.bottomCardsRevealed = false,
    this.bottomCards = const [],
    this.tablePlays = const [],
    this.currentTrickPlay,
    this.currentTurnPlayerId,
    this.consecutivePasses = 0,
    this.multiplier = 1,
    this.baseScore = 1,
    this.biddingState,
    this.activeVote,
    this.winners = const [],
    this.winSummary = '',
    this.actionLog = const [],
    this.serverNow,
    this.turnDeadlineAt,
    this.turnDurationSeconds,
    this.chatHistory = const [],
  });
  factory RoomState.fromJson(Map<String, dynamic> json) => RoomState(
    matchId: json['match_id'],
    roomCode: json['room_code'] ?? '',
    ruleId: json['rule_id'],
    ruleName: json['rule_name'] ?? '',
    playerCount: json['player_count'] ?? 0,
    maxPlayers: json['max_players'] ?? 0,
    phase: json['phase'] ?? 'lobby',
    dealingMode: json['dealing_mode'] ?? '',
    judgingMode: json['judging_mode'] ?? '',
    minPlayers: json['min_players'] ?? 0,
    players:
        (json['players'] as List?)
            ?.map((item) => RoomPlayer.fromJson(item))
            .toList() ??
        const [],
    hostPlayerId: json['host_player_id'] ?? '',
    rule: RuleDefinition.fromJson(json['rule'] ?? const <String, dynamic>{}),
    drawPileCount: json['draw_pile_count'] ?? 0,
    discardPileCount: json['discard_pile_count'] ?? 0,
    bottomCardsCount: json['bottom_cards_count'] ?? 0,
    bottomCardsRevealed: json['bottom_cards_revealed'] ?? false,
    bottomCards:
        (json['bottom_cards'] as List?)
            ?.map((item) => PlayingCard.fromJson(item))
            .toList() ??
        const [],
    tablePlays:
        (json['table_plays'] as List?)
            ?.map((item) => PlayRecord.fromJson(item))
            .toList() ??
        const [],
    currentTrickPlay: json['current_trick_play'] == null
        ? null
        : PlayRecord.fromJson(json['current_trick_play']),
    currentTurnPlayerId: json['current_turn_player_id'],
    consecutivePasses: json['consecutive_passes'] ?? 0,
    multiplier: json['multiplier'] ?? 1,
    baseScore: json['base_score'] ?? 1,
    biddingState: json['bidding_state'] == null
        ? null
        : BiddingState.fromJson(json['bidding_state']),
    activeVote: json['active_vote'] == null
        ? null
        : VoteState.fromJson(json['active_vote']),
    winners: (json['winners'] as List?)?.cast<String>() ?? const [],
    winSummary: json['win_summary'] ?? '',
    actionLog:
        (json['action_log'] as List?)?.cast<Map<String, dynamic>>() ?? const [],
    serverNow: (json['server_now'] as num?)?.toDouble(),
    turnDeadlineAt: (json['turn_deadline_at'] as num?)?.toDouble(),
    turnDurationSeconds: json['turn_duration_seconds'],
    chatHistory:
        (json['chat_history'] as List?)
            ?.map((item) => ChatMessage.fromJson(item))
            .toList() ??
        const [],
  );
  Map<String, dynamic> toJson() => {
    'match_id': matchId,
    'room_code': roomCode,
    'rule_id': ruleId,
    'rule_name': ruleName,
    'player_count': playerCount,
    'max_players': maxPlayers,
    'phase': phase,
    'dealing_mode': dealingMode,
    'judging_mode': judgingMode,
    'min_players': minPlayers,
    'players': players.map((item) => item.toJson()).toList(),
    'host_player_id': hostPlayerId,
    'rule': rule.toJson(),
    'draw_pile_count': drawPileCount,
    'discard_pile_count': discardPileCount,
    'bottom_cards_count': bottomCardsCount,
    'bottom_cards_revealed': bottomCardsRevealed,
    'bottom_cards': bottomCards.map((item) => item.toJson()).toList(),
    'table_plays': tablePlays.map((item) => item.toJson()).toList(),
    'current_trick_play': currentTrickPlay?.toJson(),
    'current_turn_player_id': currentTurnPlayerId,
    'consecutive_passes': consecutivePasses,
    'multiplier': multiplier,
    'base_score': baseScore,
    'bidding_state': biddingState?.toJson(),
    'active_vote': activeVote?.toJson(),
    'winners': List.of(winners),
    'win_summary': winSummary,
    'action_log': actionLog,
    'server_now': serverNow,
    'turn_deadline_at': turnDeadlineAt,
    'turn_duration_seconds': turnDurationSeconds,
    'chat_history': chatHistory.map((item) => item.toJson()).toList(),
  };
}

class SavedSession {
  final String roomCode;
  final String playerId;
  final String playerToken;
  final String nickname;
  final bool departed;
  const SavedSession({
    this.roomCode = '',
    this.playerId = '',
    this.playerToken = '',
    this.nickname = '',
    this.departed = false,
  });
  factory SavedSession.fromJson(Map<String, dynamic> json) => SavedSession(
    roomCode: json['room_code'] ?? '',
    playerId: json['player_id'] ?? '',
    playerToken: json['player_token'] ?? '',
    nickname: json['nickname'] ?? '',
    departed: json['departed'] ?? false,
  );
  Map<String, dynamic> toJson() => {
    'room_code': roomCode,
    'player_id': playerId,
    'player_token': playerToken,
    'nickname': nickname,
    'departed': departed,
  };
}

class TunnelInfo {
  final bool enabled;
  final String? provider;
  final String status;
  final String? publicUrl;
  final String? error;
  const TunnelInfo({
    this.enabled = false,
    this.provider,
    this.status = 'off',
    this.publicUrl,
    this.error,
  });
  factory TunnelInfo.fromJson(Map<String, dynamic> json) => TunnelInfo(
    enabled: json['enabled'] ?? false,
    provider: json['provider'],
    status: json['status'] ?? 'off',
    publicUrl: json['public_url'],
    error: json['error'],
  );
  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'provider': provider,
    'status': status,
    'public_url': publicUrl,
    'error': error,
  };
}

class ServerInfo {
  final String host;
  final int port;
  final List<String> urls;
  final List<String> localUrls;
  final List<String> lanUrls;
  final List<String> vpnMeshUrls;
  final String? publicUrl;
  final TunnelInfo tunnel;
  final List<String> virtualNicsFiltered;
  const ServerInfo({
    this.host = '',
    this.port = 0,
    this.urls = const [],
    this.localUrls = const [],
    this.lanUrls = const [],
    this.vpnMeshUrls = const [],
    this.publicUrl,
    this.tunnel = const TunnelInfo(),
    this.virtualNicsFiltered = const [],
  });
  factory ServerInfo.fromJson(Map<String, dynamic> json) => ServerInfo(
    host: json['host'] ?? '',
    port: json['port'] ?? 0,
    urls: (json['urls'] as List?)?.cast<String>() ?? const [],
    localUrls: (json['local_urls'] as List?)?.cast<String>() ?? const [],
    lanUrls: (json['lan_urls'] as List?)?.cast<String>() ?? const [],
    vpnMeshUrls: (json['vpn_mesh_urls'] as List?)?.cast<String>() ?? const [],
    publicUrl: json['public_url'],
    tunnel: TunnelInfo.fromJson(json['tunnel'] ?? const <String, dynamic>{}),
    virtualNicsFiltered:
        (json['virtual_nics_filtered'] as List?)?.cast<String>() ?? const [],
  );
  Map<String, dynamic> toJson() => {
    'host': host,
    'port': port,
    'urls': List.of(urls),
    'local_urls': List.of(localUrls),
    'lan_urls': List.of(lanUrls),
    'vpn_mesh_urls': List.of(vpnMeshUrls),
    'public_url': publicUrl,
    'tunnel': tunnel.toJson(),
    'virtual_nics_filtered': List.of(virtualNicsFiltered),
  };
}
