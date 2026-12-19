const Map<String, String> kPresetAvatars = {
  'spade': '♠',
  'heart': '♥',
  'diamond': '♦',
  'club': '♣',
  'crown': '♛',
  'joker': '★',
};

class ProfileAuth {
  final String profileId;
  final String profileToken;
  const ProfileAuth({this.profileId = '', this.profileToken = ''});
  factory ProfileAuth.fromJson(Map<String, dynamic> json) => ProfileAuth(
    profileId: json['profile_id'] ?? '',
    profileToken: json['profile_token'] ?? '',
  );
  Map<String, dynamic> toJson() => {
    'profile_id': profileId,
    'profile_token': profileToken,
  };
}

class MatchHistoryEntry {
  final String roomCode;
  final String ruleName;
  final String role;
  final String result;
  final List<Map<String, dynamic>> players;
  final String finishedAt;
  const MatchHistoryEntry({
    this.roomCode = '',
    this.ruleName = '',
    this.role = '',
    this.result = '',
    this.players = const [],
    this.finishedAt = '',
  });
  factory MatchHistoryEntry.fromJson(Map<String, dynamic> json) =>
      MatchHistoryEntry(
        roomCode: json['room_code'] ?? '',
        ruleName: json['rule_name'] ?? '',
        role: json['role'] ?? '',
        result: json['result'] ?? '',
        players:
            (json['players'] as List?)?.cast<Map<String, dynamic>>() ??
            const [],
        finishedAt: json['finished_at'] ?? '',
      );
  Map<String, dynamic> toJson() => {
    'room_code': roomCode,
    'rule_name': ruleName,
    'role': role,
    'result': result,
    'players': players,
    'finished_at': finishedAt,
  };
}

class PlayerProfile {
  final String id;
  final String nickname;
  final String? avatarUrl;
  final String bio;
  final String title;
  final String favoritePackId;
  final int gamesPlayed;
  final int gamesWon;
  final double winRate;
  final int rulesPublished;
  final List<MatchHistoryEntry> recentMatches;
  final String? createdAt;
  final String? updatedAt;
  const PlayerProfile({
    this.id = '',
    this.nickname = '',
    this.avatarUrl,
    this.bio = '',
    this.title = '',
    this.favoritePackId = 'base',
    this.gamesPlayed = 0,
    this.gamesWon = 0,
    this.winRate = 0.0,
    this.rulesPublished = 0,
    this.recentMatches = const [],
    this.createdAt,
    this.updatedAt,
  });
  factory PlayerProfile.fromJson(Map<String, dynamic> json) => PlayerProfile(
    id: json['id'] ?? '',
    nickname: json['nickname'] ?? '',
    avatarUrl: json['avatar_url'],
    bio: json['bio'] ?? '',
    title: json['title'] ?? '',
    favoritePackId: json['favorite_pack_id'] ?? 'base',
    gamesPlayed: json['games_played'] ?? 0,
    gamesWon: json['games_won'] ?? 0,
    winRate: (json['win_rate'] as num?)?.toDouble() ?? 0.0,
    rulesPublished: json['rules_published'] ?? 0,
    recentMatches:
        (json['recent_matches'] as List?)
            ?.map((item) => MatchHistoryEntry.fromJson(item))
            .toList() ??
        const [],
    createdAt: json['created_at'],
    updatedAt: json['updated_at'],
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'nickname': nickname,
    'avatar_url': avatarUrl,
    'bio': bio,
    'title': title,
    'favorite_pack_id': favoritePackId,
    'games_played': gamesPlayed,
    'games_won': gamesWon,
    'win_rate': winRate,
    'rules_published': rulesPublished,
    'recent_matches': recentMatches.map((item) => item.toJson()).toList(),
    'created_at': createdAt,
    'updated_at': updatedAt,
  };
}
