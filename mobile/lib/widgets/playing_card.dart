import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../models/card_model.dart';
import '../services/media_urls.dart';
import '../theme/xcard_theme.dart';

/// Full-bleed 5:7 playing card widget matching the Web Anime Minimalist design:
/// - ONLY 2 diagonal corners (`tl` & 180°-rotated `br`) — NEVER 4 corners
/// - Exact 5-stop silky elliptical corner fade (0.92 -> 0.78 -> 0.48 -> 0.18 -> 0)
/// - Supports SVG (`base`), WebP/PNG (`gemini_starry_catgirl` & custom uploads),
///   with graceful fallback to `/assets/base_deck/<kind>.svg` and crisp vector fallback
/// - 3D physical bottom edge & layered shadow + lift when selected / drag-previewed
class PlayingCardWidget extends StatelessWidget {
  final PlayingCard card;
  final String baseUrl;
  final Map<String, String> facesMap;
  final double width;
  final bool selected;
  final bool dragPreview;
  final bool showGuides;
  final bool interactive;
  final VoidCallback? onTap;

  const PlayingCardWidget({
    super.key,
    required this.card,
    required this.baseUrl,
    this.facesMap = const {},
    this.width = 76,
    this.selected = false,
    this.dragPreview = false,
    this.showGuides = false,
    this.interactive = false,
    this.onTap,
  });

  bool get _isJoker => card.kind == 'SJ' || card.kind == 'BJ';

  Color get _inkColor {
    if (card.kind == 'BJ' || card.suit == 'hearts' || card.suit == 'diamonds') {
      return XCardColors.danger;
    }
    if (card.kind == 'SJ') return XCardColors.accent;
    return XCardColors.text;
  }

  String get _suitSymbol => kSuitSymbols[card.suit] ?? '♠';

  String get _semanticLabel {
    if (_isJoker) return card.kind == 'BJ' ? '大王' : '小王';
    return '$_suitSymbol${card.kind}';
  }

  @override
  Widget build(BuildContext context) {
    final height = width * 7 / 5;
    final radius = (width * 0.082).clamp(4.0, 14.0);
    final faceUrl = resolveFaceUrl(baseUrl, card.kind, facesMap);
    final fallbackUrl = resolveFaceUrl(baseUrl, card.kind, const {});
    final lift = selected ? -16.0 : (dragPreview ? -9.0 : 0.0);

    final cardVisual = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      transform: Matrix4.translationValues(0, lift, 0),
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: selected || dragPreview
              ? XCardColors.sky
              : XCardColors.cardBorder,
          width: selected ? 1.8 : 1.0,
        ),
        boxShadow: [
          // Crisp physical paper edge stack
          const BoxShadow(
            color: Color(0xFFA8B8D6),
            offset: Offset(0, 2),
            blurRadius: 0,
          ),
          BoxShadow(
            color: selected
                ? const Color(0x45405ED7)
                : const Color(0x2826325B),
            offset: Offset(0, selected ? 10 : 4),
            blurRadius: selected ? 18 : 8,
          ),
          if (selected || dragPreview)
            BoxShadow(
              color: XCardColors.sky.withValues(alpha: selected ? 0.32 : 0.2),
              spreadRadius: selected ? 1.2 : 0.6,
              blurRadius: 6,
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(math.max(2.0, radius - 0.8)),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Full-bleed artwork (SVG or WebP/PNG with automatic fallback)
            _CardArtworkLayer(
              url: faceUrl,
              fallbackUrl: fallbackUrl,
              kind: card.kind,
              suitSymbol: _suitSymbol,
              inkColor: _inkColor,
            ),

            // 2. Exact 5-stop silky elliptical corner fade under ONLY tl & br corners
            IgnorePointer(
              child: CustomPaint(
                painter: _CornerFadePainter(
                  isJoker: _isJoker,
                  showGuides: showGuides,
                ),
              ),
            ),

            // 3. Top-left diagonal corner index (1 of 2)
            Positioned(
              key: ValueKey('card-corner-tl-${card.id}'),
              top: height * 0.028,
              left: width * 0.025,
              child: _CornerIndex(
                card: card,
                width: width,
                inkColor: _inkColor,
                suitSymbol: _suitSymbol,
              ),
            ),

            // 4. Bottom-right diagonal corner index rotated 180° (2 of 2)
            Positioned(
              key: ValueKey('card-corner-br-${card.id}'),
              bottom: height * 0.028,
              right: width * 0.025,
              child: Transform.rotate(
                angle: math.pi,
                child: _CornerIndex(
                  card: card,
                  width: width,
                  inkColor: _inkColor,
                  suitSymbol: _suitSymbol,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (!interactive && onTap == null) {
      return Semantics(
        label: _semanticLabel,
        image: true,
        child: cardVisual,
      );
    }

    return Semantics(
      label: _semanticLabel,
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: cardVisual,
      ),
    );
  }
}

class _CornerIndex extends StatelessWidget {
  final PlayingCard card;
  final double width;
  final Color inkColor;
  final String suitSymbol;

  const _CornerIndex({
    required this.card,
    required this.width,
    required this.inkColor,
    required this.suitSymbol,
  });

  static const _halo = [
    Shadow(color: Colors.white, blurRadius: 2),
    Shadow(color: Color(0xF2FFFFFF), blurRadius: 5),
    Shadow(color: Color(0xD1FFFFFF), blurRadius: 9),
  ];

  @override
  Widget build(BuildContext context) {
    final isJoker = card.kind == 'SJ' || card.kind == 'BJ';
    final boxWidth = (width * 0.25).clamp(11.0, 44.0);
    if (isJoker) {
      final fontSize = (width * 0.152).clamp(6.5, 24.0);
      final chars = card.kind == 'BJ' ? const ['大', '王'] : const ['小', '王'];
      return SizedBox(
        width: boxWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final c in chars)
              Text(
                c,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: fontSize,
                  height: 1.08,
                  fontWeight: FontWeight.w800,
                  color: inkColor,
                  shadows: _halo,
                ),
              ),
            Text(
              '★',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: fontSize * 0.94,
                height: 1.04,
                fontWeight: FontWeight.w800,
                color: inkColor,
                shadows: _halo,
              ),
            ),
          ],
        ),
      );
    }

    final isTen = card.kind == '10';
    final rankSize = (width * (isTen ? 0.175 : 0.205)).clamp(7.5, 34.0);
    final suitSize = (width * 0.195).clamp(7.5, 32.0);
    return SizedBox(
      width: boxWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            card.kind,
            textScaler: TextScaler.noScaling,
            maxLines: 1,
            style: TextStyle(
              fontSize: rankSize,
              height: 1.0,
              letterSpacing: isTen ? -1.1 : -0.4,
              fontWeight: FontWeight.w800,
              color: inkColor,
              shadows: _halo,
            ),
          ),
          Text(
            suitSymbol,
            textScaler: TextScaler.noScaling,
            maxLines: 1,
            style: TextStyle(
              fontSize: suitSize,
              height: 1.0,
              fontWeight: FontWeight.w700,
              color: inkColor,
              shadows: _halo,
            ),
          ),
        ],
      ),
    );
  }
}

class _CornerFadePainter extends CustomPainter {
  final bool isJoker;
  final bool showGuides;

  const _CornerFadePainter({
    required this.isJoker,
    required this.showGuides,
  });

  static const _fadeColors = <Color>[
    Color(0xEBFFFFFF), // 0.92
    Color(0xC7FFFFFF), // 0.78
    Color(0x7AFFFFFF), // 0.48
    Color(0x2EFFFFFF), // 0.18
    Color(0x00FFFFFF), // 0.00
  ];
  static const _fadeStops = <double>[0.0, 0.24, 0.50, 0.76, 1.0];

  @override
  void paint(Canvas canvas, Size size) {
    final rx = size.width * 0.56;
    final ry = size.height * (isJoker ? 0.64 : 0.52);
    if (rx <= 0 || ry <= 0) return;

    void paintCorner(Offset origin) {
      canvas.save();
      canvas.translate(origin.dx, origin.dy);
      canvas.scale(rx, ry);
      final paint = Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          1.0,
          _fadeColors,
          _fadeStops,
        );
      canvas.drawCircle(Offset.zero, 1.0, paint);
      if (showGuides) {
        final guidePaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.03
          ..color = XCardColors.accent.withValues(alpha: 0.78);
        canvas.drawCircle(Offset.zero, 0.97, guidePaint);
      }
      canvas.restore();
    }

    paintCorner(Offset.zero);
    paintCorner(Offset(size.width, size.height));
  }

  @override
  bool shouldRepaint(_CornerFadePainter oldDelegate) =>
      oldDelegate.isJoker != isJoker || oldDelegate.showGuides != showGuides;
}

class _CardArtworkLayer extends StatelessWidget {
  final String url;
  final String fallbackUrl;
  final String kind;
  final String suitSymbol;
  final Color inkColor;

  const _CardArtworkLayer({
    required this.url,
    required this.fallbackUrl,
    required this.kind,
    required this.suitSymbol,
    required this.inkColor,
  });

  bool _isSvg(String value) {
    final path = Uri.tryParse(value)?.path.toLowerCase() ?? value.toLowerCase();
    return path.endsWith('.svg');
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = _OfflineCardFallback(
      kind: kind,
      suitSymbol: suitSymbol,
      inkColor: inkColor,
    );

    if (_isSvg(url)) {
      return SvgPicture.network(
        url,
        fit: BoxFit.cover,
        placeholderBuilder: (_) => placeholder,
        errorBuilder: (_, _, _) => placeholder,
      );
    }

    return Image.network(
      url,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : placeholder,
      errorBuilder: (context, error, stackTrace) {
        if (url != fallbackUrl && _isSvg(fallbackUrl)) {
          return SvgPicture.network(
            fallbackUrl,
            fit: BoxFit.cover,
            placeholderBuilder: (_) => placeholder,
            errorBuilder: (_, _, _) => placeholder,
          );
        }
        return placeholder;
      },
    );
  }
}

class _OfflineCardFallback extends StatelessWidget {
  final String kind;
  final String suitSymbol;
  final Color inkColor;

  const _OfflineCardFallback({
    required this.kind,
    required this.suitSymbol,
    required this.inkColor,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF7F9FF), Color(0xFFEEF3FF)],
        ),
      ),
      child: Center(
        child: Text(
          kind == 'BJ' || kind == 'SJ' ? '★' : suitSymbol,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: 28,
            color: inkColor.withValues(alpha: 0.24),
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// Face-down playing card back widget matching `.xcard-back`.
class CardBackWidget extends StatelessWidget {
  final String baseUrl;
  final double width;

  const CardBackWidget({
    super.key,
    required this.baseUrl,
    this.width = 44,
  });

  @override
  Widget build(BuildContext context) {
    final height = width * 7 / 5;
    final radius = (width * 0.085).clamp(4.0, 12.0);
    final url = Uri.tryParse(baseUrl)?.resolve('/assets/base_deck/back.svg');

    final fallback = DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2B3A70), Color(0xFF3E4E94)],
        ),
      ),
      child: Center(
        child: Container(
          margin: EdgeInsets.all((width * 0.1).clamp(2.5, 6.0)),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(math.max(2.0, radius - 2)),
            border: Border.all(
              color: const Color(0x66D5E0FF),
              width: 1,
            ),
          ),
          child: Center(
            child: Text(
              '✦',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: (width * 0.34).clamp(10.0, 22.0),
                color: const Color(0xB8E6EDFF),
              ),
            ),
          ),
        ),
      ),
    );

    return Semantics(
      label: '未公开的牌',
      image: true,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: XCardColors.cardBack,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: const Color(0xFFE1E8FF), width: 1),
          boxShadow: const [
            BoxShadow(
              color: Color(0x2A1F2B52),
              offset: Offset(0, 2),
              blurRadius: 5,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(math.max(2.0, radius - 1)),
          child: url == null
              ? fallback
              : SvgPicture.network(
                  url.toString(),
                  fit: BoxFit.cover,
                  placeholderBuilder: (_) => fallback,
                  errorBuilder: (_, _, _) => fallback,
                ),
        ),
      ),
    );
  }
}

/// Preview helper for Card Studio & Entry screen mini previews.
PlayingCard previewCard(String kind, [String suit = 'spades']) => PlayingCard(
  id: 'preview-$suit-$kind',
  kind: kind,
  suit: (kind == 'SJ' || kind == 'BJ') ? 'joker' : suit,
);
