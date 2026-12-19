import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xcard_mobile/main.dart';
import 'package:xcard_mobile/models/card_model.dart';
import 'package:xcard_mobile/models/profile_model.dart';
import 'package:xcard_mobile/models/room_model.dart';
import 'package:xcard_mobile/models/rule_model.dart';
import 'package:xcard_mobile/services/app_state.dart';
import 'package:xcard_mobile/theme/xcard_theme.dart';
import 'package:xcard_mobile/widgets/playing_card.dart';

class _MemoryPrefs implements PreferencesStore {
  final Map<String, String> _data = {};
  @override
  Future<String?> read(String key) async => _data[key];
  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      _data.remove(key);
    } else {
      _data[key] = value;
    }
  }
}

Future<XCardAppState> _makeTestState() async {
  final client = MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('/health')) {
      return http.Response(jsonEncode({'status': 'ok'}), 200);
    }
    if (path.endsWith('/community/rules')) {
      return http.Response(
        jsonEncode({
          'items': [
            const CommunityRuleEntry(
              id: 'doudizhu',
              name: '斗地主（经典三人）',
              author: 'Official',
              description: '经典三人斗地主',
              isOfficial: true,
              dealingMode: 'auto_deal',
              judgingMode: 'auto_judge',
              minPlayers: 3,
              maxPlayers: 3,
              ruleDefinition: RuleDefinition(
                id: 'doudizhu',
                name: '斗地主（经典三人）',
                minPlayers: 3,
                maxPlayers: 3,
                timing: TimingConfig(enabled: true, turnSeconds: 25, locked: true),
              ),
            ).toJson(),
          ],
          'total': 1,
          'limit': 12,
          'offset': 0,
        }),
        200,
      );
    }
    return http.Response(jsonEncode({'items': []}), 200);
  });

  final state = XCardAppState(preferences: _MemoryPrefs(), client: client);
  await state.initialize();
  state.serverInfo = const ServerInfo(
    host: '0.0.0.0',
    port: 8000,
    lanUrls: ['http://10.3.47.237:8000'],
  );
  state.nickname = '星夜猫猫';
  state.profile = const PlayerProfile(
    id: 'prof-1',
    nickname: '星夜猫猫',
    avatarUrl: 'preset:crown',
    title: '星空牌手',
    bio: '喜欢二次元简约风格卡牌',
    gamesPlayed: 12,
    gamesWon: 8,
    winRate: 66.7,
    rulesPublished: 2,
  );
  state.packs = const [
    CardFacePack(
      id: 'base',
      name: '基础默认卡面',
      author: 'Official',
      isBuiltin: true,
      faces: {'A': '/assets/base_deck/A.svg'},
    ),
    CardFacePack(
      id: 'gemini_starry_catgirl',
      name: 'Gemini 星空猫娘',
      author: 'Official',
      isBuiltin: true,
      faces: {'A': '/assets/gemini_starry_catgirl/A.webp'},
    ),
  ];
  state.rules = const [
    CommunityRuleEntry(
      id: 'doudizhu',
      name: '斗地主（经典三人）',
      author: 'Official',
      description: '经典三人斗地主',
      isOfficial: true,
      dealingMode: 'auto_deal',
      judgingMode: 'auto_judge',
      minPlayers: 3,
      maxPlayers: 3,
      ruleDefinition: RuleDefinition(
        id: 'doudizhu',
        name: '斗地主（经典三人）',
        minPlayers: 3,
        maxPlayers: 3,
        timing: TimingConfig(enabled: true, turnSeconds: 25, locked: true),
      ),
    ),
  ];
  return state;
}

void main() {
  testWidgets('PlayingCardWidget renders ONLY 2 diagonal corners (tl & br)', (
    tester,
  ) async {
    const ace = PlayingCard(
      id: 'c-ace',
      suit: 'hearts',
      kind: 'A',
      label: '♥A',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildXCardTheme(),
        home: const Scaffold(
          body: Center(
            child: PlayingCardWidget(
              card: ace,
              baseUrl: 'http://127.0.0.1:8000',
              width: 90,
            ),
          ),
        ),
      ),
    );

    final tlCorner = find.byKey(const ValueKey('card-corner-tl-c-ace'));
    final brCorner = find.byKey(const ValueKey('card-corner-br-c-ace'));
    expect(tlCorner, findsOneWidget);
    expect(brCorner, findsOneWidget);
    // Exactly 2 rank labels ('A') and 1 suit in each of the 2 diagonal corners — never 4 corners!
    expect(find.text('A'), findsNWidgets(2));
    expect(
      find.descendant(of: tlCorner, matching: find.text('♥')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: brCorner, matching: find.text('♥')),
      findsOneWidget,
    );
  });

  testWidgets('PlayingCardWidget renders Joker stacked indices on 2 corners', (
    tester,
  ) async {
    const bj = PlayingCard(
      id: 'c-bj',
      suit: 'joker',
      kind: 'BJ',
      label: '大王',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildXCardTheme(),
        home: const Scaffold(
          body: Center(
            child: PlayingCardWidget(
              card: bj,
              baseUrl: 'http://127.0.0.1:8000',
              width: 90,
              showGuides: true,
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('card-corner-tl-c-bj')), findsOneWidget);
    expect(find.byKey(const ValueKey('card-corner-br-c-bj')), findsOneWidget);
    expect(find.text('大'), findsNWidgets(2));
    expect(find.text('王'), findsNWidgets(2));
  });

  testWidgets(
    '5-tab navigation & Card Studio official pack work with zero overflow at 360x792',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2376);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = await _makeTestState();
      addTearDown(state.dispose);

      await tester.pumpWidget(XCardApp(appState: state, autoConnect: false));
      await tester.pumpAndSettle();

      expect(find.text('好朋友，来一局。'), findsOneWidget);

      // Tab 2: Card Studio
      await tester.tap(find.text('卡面工坊'));
      await tester.pumpAndSettle();
      expect(find.text('Gemini 星空猫娘'), findsOneWidget);
      await tester.tap(find.text('Gemini 星空猫娘'));
      await tester.pumpAndSettle();
      expect(find.text('官方立绘 · 只读'), findsOneWidget);
      await tester.tap(find.text('装备这套卡面'));
      await tester.pumpAndSettle();
      expect(state.packId, 'gemini_starry_catgirl');

      // Tab 3: Rule Editor
      await tester.tap(find.text('规则工坊'));
      await tester.pumpAndSettle();
      expect(find.text('自由设计卡牌玩法'), findsOneWidget);

      // Tab 4: Community
      await tester.tap(find.text('规则社区'));
      await tester.pumpAndSettle();

      // Tab 5: Profile (verify 66.7 winRate renders 67%, not 6670%)
      await tester.tap(find.text('个人主页'));
      await tester.pumpAndSettle();
      expect(find.text('67%'), findsOneWidget);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '4-player table with 20-card hand, peasant role, and AppBar room pill has zero overflow at 360x792',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2376);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = await _makeTestState();
      addTearDown(state.dispose);

      state.session = const SavedSession(
        roomCode: 'FULL4P99',
        playerId: 'p1',
        playerToken: 'tok1',
        nickname: '超级长名字星夜猫猫测试账号',
      );
      state.connection = 'connected';
      state.roomState = RoomState(
        roomCode: 'FULL4P99',
        ruleName: '四人自定义超长玩法测试',
        phase: 'playing',
        playerCount: 4,
        maxPlayers: 4,
        minPlayers: 2,
        hostPlayerId: 'p1',
        currentTurnPlayerId: 'p2',
        rule: const RuleDefinition(
          name: '四人自定义超长玩法测试',
          timing: TimingConfig(
            enabled: true,
            turnSeconds: 25,
            timeoutAction: 'notify_only',
          ),
        ),
        players: [
          RoomPlayer(
            playerId: 'p1',
            nickname: '超级长名字星夜猫猫测试账号',
            seatIndex: 0,
            role: 'landlord',
            connected: true,
            handCount: 20,
            hand: List.generate(
              20,
              (i) => PlayingCard(
                id: 'c-$i',
                suit: const ['spades', 'hearts', 'clubs', 'diamonds'][i % 4],
                kind: kCardKinds[i % kCardKinds.length],
              ),
            ),
          ),
          const RoomPlayer(
            playerId: 'p2',
            nickname: '一号农民超级长名字',
            seatIndex: 1,
            role: 'peasant',
            connected: true,
            handCount: 17,
          ),
          const RoomPlayer(
            playerId: 'p3',
            nickname: '二号农民测试',
            seatIndex: 2,
            role: 'peasant',
            connected: true,
            handCount: 17,
          ),
          const RoomPlayer(
            playerId: 'p4',
            nickname: '三号农民测试',
            seatIndex: 3,
            role: 'peasant',
            connected: true,
            handCount: 3,
          ),
        ],
      );

      await tester.pumpWidget(XCardApp(appState: state, autoConnect: false));
      await tester.pumpAndSettle();

      // Backend 'peasant' role renders as '农民', never raw English 'peasant'
      expect(find.text('农民'), findsWidgets);
      expect(find.text('peasant'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Live manual-judge table renders active vote banner cleanly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2376);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final state = await _makeTestState();
    addTearDown(state.dispose);

    state.session = const SavedSession(
      roomCode: 'VOTE01',
      playerId: 'p1',
      playerToken: 'tok1',
      nickname: '星夜猫猫',
    );
    state.connection = 'connected';
    state.roomState = const RoomState(
      roomCode: 'VOTE01',
      ruleName: '自由沙盒（人工表决）',
      phase: 'playing',
      playerCount: 3,
      maxPlayers: 4,
      minPlayers: 2,
      hostPlayerId: 'p1',
      drawPileCount: 24,
      currentTurnPlayerId: 'p1',
      rule: RuleDefinition(
        name: '自由沙盒（人工表决）',
        dealing: DealingConfig(mode: 'manual_draw', allowManualDraw: true),
        judging: JudgingConfig(
          mode: 'manual_judge',
          manualVoteVerdicts: ['win', 'eliminate'],
          manualTurnFreePlay: true,
          turnEnforced: false,
        ),
      ),
      players: [
        RoomPlayer(
          playerId: 'p1',
          nickname: '星夜猫猫',
          seatIndex: 0,
          connected: true,
          handCount: 3,
          hand: [
            PlayingCard(id: 'c1', suit: 'spades', kind: 'A'),
            PlayingCard(id: 'c2', suit: 'hearts', kind: 'K'),
            PlayingCard(id: 'c3', suit: 'clubs', kind: 'Q'),
          ],
        ),
        RoomPlayer(
          playerId: 'p2',
          nickname: '电脑玩家',
          seatIndex: 1,
          connected: true,
          handCount: 4,
        ),
        RoomPlayer(
          playerId: 'p3',
          nickname: '牌友丙',
          seatIndex: 2,
          connected: true,
          handCount: 2,
        ),
      ],
      activeVote: VoteState(
        id: 'v1',
        proposerId: 'p2',
        targetPlayerId: 'p3',
        verdict: 'win',
        reason: '达成约定条件',
        eligibleVoters: ['p1', 'p2'],
        votes: {'p2': 'agree'},
        status: 'open',
      ),
    );

    await tester.pumpWidget(XCardApp(appState: state, autoConnect: false));
    await tester.pumpAndSettle();

    expect(find.text('表决进行中'), findsOneWidget);
    expect(find.text('同意 1/2'), findsOneWidget);
    expect(find.text('同意'), findsOneWidget);
    expect(find.text('反对'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
