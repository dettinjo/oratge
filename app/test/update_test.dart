import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oratge/data/notify_settings.dart';
import 'package:oratge/data/profile.dart';
import 'package:oratge/data/update.dart';
import 'package:oratge/theme/oratge_tokens.dart';
import 'package:oratge/ui/components/update_banner.dart';
import 'package:oratge/ui/screens/notifications_screen.dart';
import 'package:oratge/ui/screens/profile_screens.dart';
import 'package:oratge/ui/screens/today_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

Future<void> _pumpScreen(
  WidgetTester tester,
  Widget screen, {
  required AppState state,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(routes: [GoRoute(path: '/', builder: (c, s) => Scaffold(body: screen))]);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp.router(theme: oratgeTheme(Brightness.dark), routerConfig: router),
    ),
  );
  for (var i = 0; i < 40 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('version comparison', () {
    test('higher build code is an update; equal or lower is not', () {
      expect(isUpdateAvailable(availableCode: 17, installedBuild: 16), isTrue);
      expect(isUpdateAvailable(availableCode: 16, installedBuild: 16), isFalse);
      expect(isUpdateAvailable(availableCode: 15, installedBuild: 16), isFalse);
    });

    test('dev build (appBuild 0) never reports an update', () {
      expect(isUpdateAvailable(availableCode: 99, installedBuild: 0), isFalse);
    });
  });

  group('notify once per version', () {
    final update17 = const AppUpdate(
      platform: 'android',
      version: '0.17.0',
      code: 17,
      url: 'https://oratge.example/app/oratge-android.apk',
      notes: 'Faster radar',
    );
    final update18 = const AppUpdate(
      platform: 'android',
      version: '0.18.0',
      code: 18,
      url: 'https://oratge.example/app/oratge-android.apk',
    );

    test('notifies once per version and notifies again when a newer version arrives', () async {
      final prefs = await SharedPreferences.getInstance();
      final sent = <(String, String)>[];
      final profile = {...defaultProfile};

      final first = await notifyIfNewUpdate(
        update17,
        profile,
        prefs,
        installedBuild: 16,
        installedVersion: '0.16.0',
        onNotify: (u, title, body) async => sent.add((title, body)),
      );
      expect(first, isTrue);
      expect(sent, [('Oratge 0.17.0 is available', 'Tap to download and install. Installed: 0.16.0.')]);
      expect(prefs.getString('update:notified'), '0.17.0');

      // Same version does not notify again.
      final second = await notifyIfNewUpdate(
        update17,
        profile,
        prefs,
        installedBuild: 16,
        installedVersion: '0.16.0',
        onNotify: (u, title, body) async => sent.add((title, body)),
      );
      expect(second, isFalse);
      expect(sent, hasLength(1));

      // Newer version notifies again.
      final third = await notifyIfNewUpdate(
        update18,
        profile,
        prefs,
        installedBuild: 16,
        installedVersion: '0.16.0',
        onNotify: (u, title, body) async => sent.add((title, body)),
      );
      expect(third, isTrue);
      expect(sent, hasLength(2));
      expect(prefs.getString('update:notified'), '0.18.0');
    });

    test('respects master switch and App updates toggle, ignores quiet hours and maxPerDay', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('alerts:count:2026-12-17', 99);

      // Quiet hours active (00–23) and maxPerDay: 1, still notifies because update notifications are exempt.
      final quietCfg = NotifySettings(on: true, updates: true, quiet: true, quietFrom: 0, quietTo: 23, maxPerDay: 1);
      expect(shouldNotifyUpdate(update17, {'notify': quietCfg.toJson()}, prefs, installedBuild: 16), isTrue);

      // Master switch off -> suppressed.
      final masterOff = NotifySettings(on: false, updates: true);
      expect(shouldNotifyUpdate(update17, {'notify': masterOff.toJson()}, prefs, installedBuild: 16), isFalse);

      // App updates toggle off -> suppressed.
      final updatesOff = NotifySettings(on: true, updates: false);
      expect(shouldNotifyUpdate(update17, {'notify': updatesOff.toJson()}, prefs, installedBuild: 16), isFalse);

      // Dev build -> suppressed.
      expect(shouldNotifyUpdate(update17, {'notify': quietCfg.toJson()}, prefs, installedBuild: 0), isFalse);
    });
  });

  group('UpdateService', () {
    test('checks server, throttles to 6 h, dismisses until next version', () async {
      final prefs = await SharedPreferences.getInstance();
      var now = DateTime(2026, 12, 17, 10, 0);
      var requests = 0;
      var serverCode = 17;
      var serverVer = '0.17.0';
      final client = MockClient((req) async {
        requests++;
        expect(req.url.toString(), 'https://oratge.tailnet/app/latest?platform=android');
        expect(req.headers.containsKey('Authorization'), isFalse);
        return http.Response(
          jsonEncode({
            'ok': true,
            'platform': 'android',
            'version': serverVer,
            'code': serverCode,
            'url': '/app/oratge-android.apk',
            'file': 'Oratge-Android-$serverVer.apk',
            'built': '2026-12-17T09:00:00+00:00',
            'notes': 'Wind chart fix',
            'size': 12345,
          }),
          200,
        );
      });

      final notified = <String>[];
      final svc = UpdateService(
        baseUrl: () => 'https://oratge.tailnet',
        profile: () => {...defaultProfile},
        prefs: prefs,
        client: client,
        platform: 'android',
        installedBuild: 16,
        installedVersion: '0.16.0',
        clock: () => now,
        onNotify: (u, title, body) async => notified.add(u.version),
      );

      await svc.check(force: true);
      expect(requests, 1);
      expect(svc.hasUpdate, isTrue);
      expect(svc.showBanner, isTrue);
      expect(svc.latest!.url, 'https://oratge.tailnet/app/oratge-android.apk');
      expect(notified, ['0.17.0']);

      // Within 6 h: non-forced check is throttled.
      now = now.add(const Duration(hours: 3));
      await svc.check();
      expect(requests, 1);

      // Dismiss hides banner for 0.17.0.
      await svc.dismiss();
      expect(svc.showBanner, isFalse);

      // After 6 h: newer version 0.18.0 re-shows banner and notifies once.
      now = now.add(const Duration(hours: 4));
      serverCode = 18;
      serverVer = '0.18.0';
      await svc.check();
      expect(requests, 2);
      expect(svc.showBanner, isTrue);
      expect(notified, ['0.17.0', '0.18.0']);
    });

    test('unreachable server never throws and shows no banner', () async {
      final client = MockClient((_) async => throw const SocketException('unreachable'));
      final svc = UpdateService(
        baseUrl: () => 'https://oratge.tailnet',
        profile: () => {...defaultProfile},
        client: client,
        platform: 'android',
        installedBuild: 16,
        installedVersion: '0.16.0',
      );

      await svc.check(force: true);
      expect(svc.latest, isNull);
      expect(svc.hasUpdate, isFalse);
      expect(svc.showBanner, isFalse);
    });

    test('web/unsupported platform (null) is a no-op', () async {
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response('{}', 200);
      });
      final svc = UpdateService(
        baseUrl: () => 'https://oratge.tailnet',
        profile: () => {...defaultProfile},
        client: client,
        installedBuild: 16,
        installedVersion: '0.16.0',
      );
      // On linux/test host currentPlatform() is null unless overridden.
      expect(svc.platform, isNull);
      await svc.check(force: true);
      expect(requests, 0);
      expect(svc.showBanner, isFalse);
    });
  });

  group('UpdateBanner and UI widgets', () {
    UpdateService fakeService({
      required int installedBuild,
      AppUpdate? initialLatest,
      SharedPreferences? prefs,
      Future<bool> Function(Uri)? launcher,
    }) =>
        UpdateService(
          baseUrl: () => 'https://oratge.tailnet',
          profile: () => {...defaultProfile},
          prefs: prefs,
          platform: 'android',
          installedBuild: installedBuild,
          installedVersion: installedBuild == 0 ? '0.0.0' : '0.16.0',
          initialLatest: initialLatest ??
              const AppUpdate(
                platform: 'android',
                version: '0.17.0',
                code: 17,
                url: 'https://oratge.tailnet/app/oratge-android.apk',
                notes: 'Improved rain bars',
              ),
          launcher: launcher,
        );

    testWidgets('Today shows banner, launches download URL, and Later dismisses it', (tester) async {
      final prefs = await SharedPreferences.getInstance();
      Uri? launched;
      final svc = fakeService(
        installedBuild: 16,
        prefs: prefs,
        launcher: (u) async {
          launched = u;
          return true;
        },
      );
      final state = AppState(prefs, updates: svc);

      await _pumpScreen(tester, const TodayScreen(), state: state);

      expect(find.text('Update to 0.17.0'), findsOneWidget);
      expect(find.text('Improved rain bars'), findsOneWidget);
      expect(find.text(UpdateBanner.installHint), findsOneWidget);

      await tester.tap(find.text('Download & install'));
      await tester.pump();
      expect(launched.toString(), 'https://oratge.tailnet/app/oratge-android.apk');

      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(find.text('Update to 0.17.0'), findsNothing);
    });

    testWidgets('Profile shows banner and app version footer', (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final svc = fakeService(installedBuild: 16, prefs: prefs);
      final state = AppState(prefs, updates: svc);

      await _pumpScreen(tester, const ProfileScreen(), state: state);

      expect(find.text('Update to 0.17.0'), findsOneWidget);
      final versionText = find.text('Version $appVersion ($appBuild)');
      await tester.scrollUntilVisible(versionText, 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(versionText, findsOneWidget);
    });

    testWidgets('dev build (appBuild 0) never shows the update banner', (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final svc = fakeService(
        installedBuild: 0,
        prefs: prefs,
        initialLatest: const AppUpdate(
          platform: 'android',
          version: '9.9.9',
          code: 99,
          url: 'https://oratge.tailnet/app/oratge-android.apk',
        ),
      );
      final state = AppState(prefs, updates: svc);

      await _pumpScreen(tester, const TodayScreen(), state: state);
      expect(find.text('Update to 9.9.9'), findsNothing);
    });

    testWidgets('Notifications screen includes App updates toggle defaulting to on', (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final state = AppState(prefs);

      await _pumpScreen(tester, const NotificationsScreen(), state: state, size: const Size(1280, 900));
      final toggle = find.text('App updates');
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      expect(toggle, findsOneWidget);
      expect(NotifySettings.fromJson(state.profile['notify']).updates, isTrue);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(NotifySettings.fromJson(state.profile['notify']).updates, isFalse);
    });
  });
}
