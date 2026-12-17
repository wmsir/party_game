import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:shared_preferences/shared_preferences.dart';

class AppLocaleOption {
  const AppLocaleOption({
    required this.code,
    required this.nativeName,
    required this.locale,
    this.isRtl = false,
  });

  final String code;
  final String nativeName;
  final Locale locale;
  final bool isRtl;
}

class LocaleController extends ChangeNotifier {
  LocaleController._();

  static final LocaleController instance = LocaleController._();

  static const String _prefKey = 'partygame_locale_v1';

  static const List<AppLocaleOption> supportedLocales = [
    AppLocaleOption(code: 'en', nativeName: 'English', locale: Locale('en')),
    AppLocaleOption(code: 'zh-CN', nativeName: '简体中文', locale: Locale('zh', 'CN')),
    AppLocaleOption(code: 'zh-TW', nativeName: '繁體中文', locale: Locale('zh', 'TW')),
    AppLocaleOption(code: 'de', nativeName: 'Deutsch', locale: Locale('de')),
    AppLocaleOption(code: 'ja', nativeName: '日本語', locale: Locale('ja')),
    AppLocaleOption(code: 'hi', nativeName: 'हिन्दी', locale: Locale('hi')),
    AppLocaleOption(code: 'fr', nativeName: 'Français', locale: Locale('fr')),
    AppLocaleOption(code: 'ru', nativeName: 'Русский', locale: Locale('ru')),
    AppLocaleOption(code: 'it', nativeName: 'Italiano', locale: Locale('it')),
    AppLocaleOption(code: 'pt', nativeName: 'Português', locale: Locale('pt')),
    AppLocaleOption(code: 'ko', nativeName: '한국어', locale: Locale('ko')),
    AppLocaleOption(code: 'es', nativeName: 'Español', locale: Locale('es')),
    AppLocaleOption(code: 'tr', nativeName: 'Türkçe', locale: Locale('tr')),
    AppLocaleOption(code: 'id', nativeName: 'Bahasa Indonesia', locale: Locale('id')),
    AppLocaleOption(code: 'nl', nativeName: 'Nederlands', locale: Locale('nl')),
    AppLocaleOption(code: 'ar', nativeName: 'العربية', locale: Locale('ar'), isRtl: true),
    AppLocaleOption(code: 'vi', nativeName: 'Tiếng Việt', locale: Locale('vi')),
  ];

  static final Set<String> _supportedCodes = supportedLocales.map((e) => e.code).toSet();

  static List<Locale> get flutterLocales => supportedLocales.map((e) => e.locale).toList();

  String _preference = 'auto';
  String _localeCode = 'en';
  Map<String, String> _enMessages = const {};
  Map<String, String> _messages = const {};

  String get preference => _preference;
  String get localeCode => _localeCode;
  bool get isFollowingSystem => _preference == 'auto';
  bool get isRtl => _localeCode == 'ar';
  ui.TextDirection get textDirection => isRtl ? ui.TextDirection.rtl : ui.TextDirection.ltr;

  Locale get flutterLocale {
    for (final opt in supportedLocales) {
      if (opt.code == _localeCode) return opt.locale;
    }
    return const Locale('en');
  }

  String get currentNativeName => nativeNameOf(_localeCode);

  static String nativeNameOf(String code) {
    final norm = normalizeLocale(code);
    for (final opt in supportedLocales) {
      if (opt.code == norm) return opt.nativeName;
    }
    return 'English';
  }

  static String normalizeLocale(String? raw) {
    if (raw == null || raw.trim().isEmpty) return 'en';
    final cleaned = raw.trim().replaceAll('_', '-');
    if (_supportedCodes.contains(cleaned)) return cleaned;
    final lower = cleaned.toLowerCase();
    if (lower == 'en' || lower.startsWith('en-')) return 'en';
    if (lower == 'zh' || lower == 'zh-cn' || lower == 'zh-sg' || lower.startsWith('zh-hans')) {
      return 'zh-CN';
    }
    if (lower == 'zh-tw' || lower == 'zh-hk' || lower == 'zh-mo' || lower.startsWith('zh-hant')) {
      return 'zh-TW';
    }
    final base = lower.split('-').first;
    if (_supportedCodes.contains(base)) return base;
    return 'en';
  }

  static String detectSystemLocale() {
    try {
      final dispatcher = WidgetsBinding.instance.platformDispatcher;
      for (final loc in dispatcher.locales) {
        final tag = loc.toLanguageTag();
        final norm = normalizeLocale(tag);
        if (norm != 'en' || tag.toLowerCase().startsWith('en')) {
          return norm;
        }
      }
      return normalizeLocale(dispatcher.locale.toLanguageTag());
    } catch (_) {
      return 'en';
    }
  }

  Future<Map<String, String>> _loadBundle(String code) async {
    try {
      final raw = await rootBundle.loadString('assets/i18n/$code.json');
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded.map((k, v) => MapEntry(k, v?.toString() ?? ''));
      }
    } catch (_) {}
    return const {};
  }

  Future<void> init() async {
    String? saved;
    try {
      final sp = await SharedPreferences.getInstance();
      saved = sp.getString(_prefKey);
    } catch (_) {
      saved = null;
    }
    _preference = (saved == null || saved.isEmpty || saved == 'auto')
        ? 'auto'
        : normalizeLocale(saved);
    _localeCode = _preference == 'auto' ? detectSystemLocale() : _preference;
    _enMessages = await _loadBundle('en');
    _messages = _localeCode == 'en' ? _enMessages : await _loadBundle(_localeCode);
    if (_messages.isEmpty) _messages = _enMessages;
    notifyListeners();
  }

  Future<void> setLocale(String code) async {
    if (code == 'auto') {
      _preference = 'auto';
      _localeCode = detectSystemLocale();
    } else {
      final norm = normalizeLocale(code);
      _preference = norm;
      _localeCode = norm;
    }
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_prefKey, _preference);
    } catch (_) {}
    if (_enMessages.isEmpty) _enMessages = await _loadBundle('en');
    _messages = _localeCode == 'en' ? _enMessages : await _loadBundle(_localeCode);
    if (_messages.isEmpty) _messages = _enMessages;
    notifyListeners();
  }

  String t(String key, [Map<String, Object?>? params]) {
    var text = _messages[key] ?? _enMessages[key] ?? key;
    if (params != null && params.isNotEmpty) {
      params.forEach((k, v) {
        text = text.replaceAll('{$k}', '${v ?? ''}');
      });
    }
    return text;
  }

  String get _intlLocale => _localeCode.replaceAll('-', '_');

  String formatNumber(num value) {
    try {
      return NumberFormat.decimalPattern(_intlLocale).format(value);
    } catch (_) {
      return NumberFormat.decimalPattern('en_US').format(value);
    }
  }

  String formatDate(DateTime dt) {
    try {
      return DateFormat.yMMMd(_intlLocale).format(dt);
    } catch (_) {
      return DateFormat('yyyy-MM-dd').format(dt);
    }
  }
}

String partyTr(String key, [Map<String, Object?>? params]) =>
    LocaleController.instance.t(key, params);
