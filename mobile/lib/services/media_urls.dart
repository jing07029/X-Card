import '../models/card_model.dart';
import '../models/profile_model.dart';

final _unsafe = RegExp(r'[\x00-\x1f\x7f\\]');
final _avatar = RegExp(r'^/uploads/avatars/[A-Za-z0-9_-]+\.webp$');

String? resolveAvatarUrl(String baseUrl, String? raw) {
  if (raw == null) return null;
  if (raw.startsWith('preset:') &&
      kPresetAvatars.containsKey(raw.substring(7))) {
    return raw;
  }
  return _avatar.hasMatch(raw)
      ? Uri.parse(baseUrl).resolve(raw).toString()
      : null;
}

String resolveFaceUrl(
  String baseUrl,
  String kind,
  Map<String, String> facesMap,
) {
  final safeKind = kCardKinds.contains(kind) ? kind : 'A';
  final base = Uri.parse(baseUrl);
  final fallback = base.resolve('/assets/base_deck/$safeKind.svg').toString();
  final raw = facesMap[safeKind];
  if (raw == null ||
      raw.trim() != raw ||
      raw.startsWith('//') ||
      _unsafe.hasMatch(raw)) {
    return fallback;
  }
  try {
    // Uri.parse can erase dot segments, so inspect the original spelling first.
    final path = raw.split(RegExp('[?#]')).first;
    if (RegExp('%2f|%5c', caseSensitive: false).hasMatch(path)) return fallback;
    final decoded = Uri.decodeComponent(path);
    if (_unsafe.hasMatch(decoded) ||
        decoded.contains('%') ||
        decoded.split('/').any((part) => part == '.' || part == '..')) {
      return fallback;
    }
    final uri = base.resolve(raw);
    if (!['http', 'https'].contains(uri.scheme) ||
        uri.origin != base.origin ||
        uri.userInfo.isNotEmpty ||
        path.contains('@')) {
      return fallback;
    }
    var resolved = uri.removeFragment();
    if (resolved.path.startsWith('/static/assets/base_deck/')) {
      resolved = resolved.replace(path: resolved.path.substring(7));
    }
    if (![
      '/assets/base_deck/',
      '/assets/gemini_starry_catgirl/',
      '/uploads/card_faces/',
    ].any(resolved.path.startsWith)) {
      return fallback;
    }
    return resolved.toString();
  } on FormatException {
    return fallback;
  } on ArgumentError {
    return fallback;
  }
}
