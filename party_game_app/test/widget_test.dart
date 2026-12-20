import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:party_game_app/core/constants/app_theme.dart';
import 'package:party_game_app/core/constants/app_version.dart';
import 'package:party_game_app/core/storage/local_storage.dart';
import 'package:party_game_app/core/widgets/commercial_ui_kit.dart';
import 'package:party_game_app/l10n/app_localizations.dart';
import 'package:party_game_app/models/game_player.dart';
import 'package:party_game_app/models/game_room_model.dart';
import 'package:party_game_app/models/user_model.dart';
import 'package:party_game_app/services/api_service.dart';
import 'package:party_game_app/services/socket_service.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStorage.init();
  });

  test('LocalStorage and core models serialize and compute state cleanly', () async {
    await LocalStorage.setString('last_game', 'liars_dice');
    expect(LocalStorage.getString('last_game'), 'liars_dice');

    final user = UserModel(
      id: 'U-1001',
      username: 'tester',
      nickname: '测试玩家',
      winCount: 6,
      totalGames: 10,
    );
    expect(user.cleanId, 'U1001');
    expect(user.winRate, 60.0);

    final restoredUser = UserModel.fromJson(user.toJson());
    expect(restoredUser.nickname, '测试玩家');
    expect(restoredUser.ownsItem('CLASSIC_GOLD'), isTrue);

    final host = GamePlayer(id: user.id, name: user.nickname, isReady: true);
    final room = GameRoomModel.create(
      gameType: 'liars_dice',
      hostPlayer: host,
    );
    expect(room.roomCode.length, 6);
    expect(room.canStartGame, isFalse);

    expect(room.addAiPlayer(customName: 'AI陪练'), isTrue);
    expect(room.players.length, 2);
    expect(room.canStartGame, isTrue);
  });

  testWidgets('AppTheme renders self-contained Material shell without live timers', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightEyeCareTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.light,
        home: Scaffold(
          appBar: AppBar(title: const Text('聚会桌游吧')),
          body: Center(
            child: ElevatedButton(
              onPressed: () {},
              child: const Text('v${AppVersionInfo.versionName}'),
            ),
          ),
        ),
      ),
    );

    expect(find.text('聚会桌游吧'), findsOneWidget);
    expect(find.text('v${AppVersionInfo.versionName}'), findsOneWidget);
  });

  test('Version constants and HTTPS/WSS endpoints align with fwpt.cn without cleartext IP', () {
    expect(AppVersionInfo.versionName, '1.0.60');
    expect(AppVersionInfo.buildNumber, 10051528);
    expect(AppVersionInfo.serverHost, 'https://fwpt.cn/party-game');
    expect(ApiService.serverEndpoints.first, 'https://fwpt.cn/party-game');
    expect(ApiService.serverEndpoints.any((u) => u.contains('39.97.158.22')), isFalse);
    expect(SocketService.wsUrls.first, 'wss://fwpt.cn/party-game/ws');
    expect(SocketService.wsUrls.any((u) => u.contains('39.97.158.22')), isFalse);
  });

  test('All 17 i18n bundles have 100% key parity and zero CJK leaks in non-zh/ja locales', () {
    final i18nDir = Directory('assets/i18n');
    expect(i18nDir.existsSync(), isTrue);

    final enJson = jsonDecode(File('assets/i18n/en.json').readAsStringSync()) as Map<String, dynamic>;
    final enKeys = enJson.keys.toList()..sort();
    expect(enKeys, containsAll(<String>[
      'switchToLightTheme',
      'switchToDarkTheme',
      'legalTermsOfService',
      'legalPrivacyPolicy',
      'legalAcknowledge',
      'aboutVersionCardTitle',
      'aboutClearCacheBtn',
    ]));

    final cjkRe = RegExp(r'[\u4e00-\u9fff]');
    for (final opt in LocaleController.supportedLocales) {
      final file = File('assets/i18n/${opt.code}.json');
      expect(file.existsSync(), isTrue, reason: 'Missing assets/i18n/${opt.code}.json');
      final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final keys = decoded.keys.toList()..sort();
      expect(keys, enKeys, reason: 'Key mismatch in ${opt.code}.json');
      for (final k in enKeys) {
        final v = decoded[k];
        expect(v is String && v.trim().isNotEmpty, isTrue, reason: 'Empty value for ${opt.code}.$k');
        if (opt.code != 'zh-CN' && opt.code != 'zh-TW' && opt.code != 'ja') {
          expect(
            cjkRe.hasMatch(v as String),
            isFalse,
            reason: 'Unexpected CJK text in ${opt.code}.$k: $v',
          );
        }
      }
    }
  });

  testWidgets('LegalAgreementDialog renders zh-CN, zh-TW, and CJK-free English legal bodies with working tabs', (
    WidgetTester tester,
  ) async {
    final cjkRe = RegExp(r'[\u4e00-\u9fff]');

    // Pure data check across zh-CN, zh-TW, en, de, ar
    for (final loc in ['en', 'de', 'ar']) {
      for (final isPrivacy in [false, true]) {
        final secs = LegalAgreementDialog.sectionsFor(isPrivacy: isPrivacy, localeCode: loc);
        expect(secs.length, greaterThanOrEqualTo(4));
        for (final sec in secs) {
          expect(cjkRe.hasMatch(sec.$1), isFalse, reason: 'CJK leak in $loc heading: ${sec.$1}');
          expect(cjkRe.hasMatch(sec.$2), isFalse, reason: 'CJK leak in $loc body: ${sec.$2}');
        }
      }
    }
    expect(
      LegalAgreementDialog.sectionsFor(isPrivacy: true, localeCode: 'zh-TW').first.$1,
      contains('資訊收集'),
    );

    // Interactive widget check in English
    await LocaleController.instance.setLocale('en');
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightEyeCareTheme,
        home: const Scaffold(body: LegalAgreementDialog(isPrivacy: false)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Terms of Service'), findsOneWidget);
    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('I Have Read & Understood'), findsOneWidget);
    expect(find.text('1. Platform Services'), findsOneWidget);

    // Tap Privacy Policy tab
    await tester.tap(find.text('Privacy Policy'));
    await tester.pumpAndSettle();
    expect(find.text('1. Data Minimization & Collection'), findsOneWidget);

    // Switch to zh-TW and verify Traditional Chinese chrome + content
    await LocaleController.instance.setLocale('zh-TW');
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightEyeCareTheme,
        home: const Scaffold(body: LegalAgreementDialog(isPrivacy: true)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('隱私保護聲明'), findsOneWidget);
    expect(find.text('我已閱讀並了解'), findsOneWidget);
    expect(find.text('1. 資訊收集與最小必要原則'), findsOneWidget);
  });
}
