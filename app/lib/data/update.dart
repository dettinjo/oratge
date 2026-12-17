import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'notify_settings.dart';

/// Build-time app version and build number from `--dart-define=ORATGE_VERSION=... --dart-define=ORATGE_BUILD=...`.
const appVersion = String.fromEnvironment('ORATGE_VERSION', defaultValue: '0.0.0');
const appBuild = int.fromEnvironment('ORATGE_BUILD');
const _buildApi = String.fromEnvironment('ORATGE_API');

const updateNotificationId = 9001;
const updateNotificationPayload = '/update';

/// True when a published build is newer than the installed one (never true for dev builds where [installedBuild] <= 0).
bool isUpdateAvailable({required int availableCode, int installedBuild = appBuild}) =>
    installedBuild > 0 && availableCode > installedBuild;

/// Metadata for the latest installable build returned by `GET /app/latest`.
class AppUpdate {
  const AppUpdate({
    required this.platform,
    required this.version,
    required this.code,
    required this.url,
    this.file = '',
    this.built = '',
    this.notes = '',
    this.size = 0,
  });

  final String platform;
  final String version;
  final int code;
  final String url;
  final String file;
  final String built;
  final String notes;
  final int size;

  static AppUpdate? fromJson(Map<String, dynamic> j, String baseUrl) {
    if (j['ok'] != true) return null;
    final ver = '${j['version'] ?? ''}'.trim();
    final code = (j['code'] as num?)?.toInt() ?? 0;
    final rel = '${j['url'] ?? ''}'.trim();
    if (ver.isEmpty || code <= 0 || rel.isEmpty) return null;
    final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final abs = rel.startsWith('http://') || rel.startsWith('https://')
        ? rel
        : '$cleanBase${rel.startsWith('/') ? '' : '/'}$rel';
    return AppUpdate(
      platform: '${j['platform'] ?? ''}',
      version: ver,
      code: code,
      url: abs,
      file: '${j['file'] ?? ''}',
      built: '${j['built'] ?? ''}',
      notes: '${j['notes'] ?? ''}',
      size: (j['size'] as num?)?.toInt() ?? 0,
    );
  }
}

Future<({AppUpdate? update, bool notFound})> _fetchLatest({
  required String baseUrl,
  required String platform,
  http.Client? client,
}) async {
  final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  if (cleanBase.isEmpty) return (update: null, notFound: false);
  final own = client == null;
  final c = client ?? http.Client();
  try {
    final uri = Uri.parse('$cleanBase/app/latest?platform=${Uri.encodeQueryComponent(platform)}');
    final r = await c.get(uri).timeout(const Duration(seconds: 6));
    if (r.statusCode == 404) return (update: null, notFound: true);
    if (r.statusCode != 200) return (update: null, notFound: false);
    final decoded = jsonDecode(r.body);
    if (decoded is! Map) return (update: null, notFound: false);
    return (update: AppUpdate.fromJson(Map<String, dynamic>.from(decoded), cleanBase), notFound: false);
  } catch (_) {
    return (update: null, notFound: false);
  } finally {
    if (own) c.close();
  }
}

/// Fetches the latest build for [platform] from [baseUrl] with a 6 s timeout; returns `null` on 404 or any error.
Future<AppUpdate?> fetchLatestUpdate({required String baseUrl, required String platform, http.Client? client}) async =>
    (await _fetchLatest(baseUrl: baseUrl, platform: platform, client: client)).update;

/// Whether a notification should be shown for [update] (once per version, respecting the master switch and "App updates",
/// and exempt from quiet hours / daily cap).
bool shouldNotifyUpdate(
  AppUpdate update,
  Map<String, dynamic> profile,
  SharedPreferences prefs, {
  int installedBuild = appBuild,
}) {
  if (!isUpdateAvailable(availableCode: update.code, installedBuild: installedBuild)) return false;
  final cfg = NotifySettings.fromJson(profile['notify']);
  if (!cfg.on || !cfg.updates) return false;
  return prefs.getString('update:notified') != update.version;
}

/// Shows the update notification once per version and records `update:notified`.
Future<bool> notifyIfNewUpdate(
  AppUpdate update,
  Map<String, dynamic> profile,
  SharedPreferences prefs, {
  Future<FlutterLocalNotificationsPlugin> Function()? pluginProvider,
  Future<void> Function(AppUpdate update, String title, String body)? onNotify,
  int installedBuild = appBuild,
  String installedVersion = appVersion,
}) async {
  if (!shouldNotifyUpdate(update, profile, prefs, installedBuild: installedBuild)) return false;
  final title = 'Oratge ${update.version} is available';
  final body = 'Tap to download and install. Installed: $installedVersion.';
  try {
    if (onNotify != null) {
      await onNotify(update, title, body);
    } else if (pluginProvider != null) {
      final n = await pluginProvider();
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'oratge_updates',
          'App updates',
          channelDescription: 'New Oratge app releases',
          importance: Importance.high,
          priority: Priority.high,
        ),
        macOS: DarwinNotificationDetails(),
      );
      await n.show(
        id: updateNotificationId,
        title: title,
        body: body,
        notificationDetails: details,
        payload: updateNotificationPayload,
      );
    } else {
      return false;
    }
    await prefs.setString('update:notified', update.version);
    return true;
  } catch (_) {
    return false;
  }
}

/// Background-safe update check + notification (for WorkManager). Never throws.
Future<bool> checkUpdateAndNotify(
  SharedPreferences prefs, {
  http.Client? client,
  Future<FlutterLocalNotificationsPlugin> Function()? pluginProvider,
  Future<void> Function(AppUpdate update, String title, String body)? onNotify,
  String? platform,
  String defaultBaseUrl = _buildApi,
  int installedBuild = appBuild,
  String installedVersion = appVersion,
}) async {
  try {
    await prefs.reload();
    final plat = platform ?? UpdateService.currentPlatform();
    if (plat == null || installedBuild <= 0) return false;
    final rawProfile = prefs.getString('profile');
    final profile = rawProfile == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(rawProfile) as Map);
    final cfg = NotifySettings.fromJson(profile['notify']);
    if (!cfg.on || !cfg.updates) return false;
    final url = prefs.getString('server.url') ?? defaultBaseUrl;
    if (url.trim().isEmpty) return false;
    final u = await fetchLatestUpdate(baseUrl: url, platform: plat, client: client);
    if (u == null) return false;
    return await notifyIfNewUpdate(
      u,
      profile,
      prefs,
      pluginProvider: pluginProvider,
      onNotify: onNotify,
      installedBuild: installedBuild,
      installedVersion: installedVersion,
    );
  } catch (_) {
    return false;
  }
}

/// Checks the backend for newer Oratge builds on startup and foreground resume (at most every 6 hours),
/// exposes the banner state as a [ChangeNotifier], and opens the APK/DMG link externally.
class UpdateService extends ChangeNotifier {
  UpdateService({
    required this.baseUrl,
    required this.profile,
    SharedPreferences? prefs,
    this.client,
    String? platform,
    this.installedBuild = appBuild,
    this.installedVersion = appVersion,
    DateTime Function()? clock,
    Future<bool> Function(Uri)? launcher,
    this.pluginProvider,
    this.onNotify,
    AppUpdate? initialLatest,
  })  : _prefs = prefs,
        _platformOverride = platform,
        _hasPlatformOverride = platform != null,
        _clock = clock ?? DateTime.now,
        _launcher = launcher ?? ((uri) => launchUrl(uri, mode: LaunchMode.externalApplication)),
        latest = initialLatest,
        dismissedVersion = prefs?.getString('update:dismissed');

  final String Function() baseUrl;
  final Map<String, dynamic> Function() profile;
  final SharedPreferences? _prefs;
  final http.Client? client;
  final String? _platformOverride;
  final bool _hasPlatformOverride;
  final int installedBuild;
  final String installedVersion;
  final DateTime Function() _clock;
  final Future<bool> Function(Uri) _launcher;

  Future<FlutterLocalNotificationsPlugin> Function()? pluginProvider;
  Future<void> Function(AppUpdate update, String title, String body)? onNotify;

  AppUpdate? latest;
  String? dismissedVersion;
  DateTime? lastChecked;
  bool checking = false;
  AppLifecycleListener? _life;

  /// Platform string expected by `/app/latest`, or `null` on web / unsupported platforms.
  static String? currentPlatform() {
    if (kIsWeb) return null;
    if (Platform.isAndroid) return 'android';
    if (Platform.isMacOS) return 'macos';
    return null;
  }

  String? get platform => _hasPlatformOverride ? _platformOverride : currentPlatform();

  bool get hasUpdate => latest != null && isUpdateAvailable(availableCode: latest!.code, installedBuild: installedBuild);
  bool get showBanner => hasUpdate && latest!.version != dismissedVersion;

  void start() {
    if (platform == null) return;
    _life ??= AppLifecycleListener(onResume: () => unawaited(check()));
    unawaited(check(force: true));
  }

  Future<void> check({bool force = false}) async {
    final plat = platform;
    final url = baseUrl().trim();
    if (plat == null || url.isEmpty) return;
    final now = _clock();
    if (!force && lastChecked != null && now.difference(lastChecked!) < const Duration(hours: 6)) {
      return;
    }
    lastChecked = now;
    checking = true;
    notifyListeners();

    final res = await _fetchLatest(baseUrl: url, platform: plat, client: client);
    if (res.update != null) {
      latest = res.update;
    } else if (res.notFound) {
      latest = null;
    }

    if (hasUpdate && _prefs != null && (onNotify != null || pluginProvider != null)) {
      try {
        await _prefs.reload();
      } catch (_) {}
      await notifyIfNewUpdate(
        latest!,
        profile(),
        _prefs,
        pluginProvider: pluginProvider,
        onNotify: onNotify,
        installedBuild: installedBuild,
        installedVersion: installedVersion,
      );
    }

    checking = false;
    notifyListeners();
  }

  Future<void> dismiss() async {
    final u = latest;
    if (u == null) return;
    dismissedVersion = u.version;
    await _prefs?.setString('update:dismissed', dismissedVersion!);
    notifyListeners();
  }

  Future<bool> openDownload() async {
    final u = latest;
    if (u == null || u.url.isEmpty) return false;
    try {
      final uri = Uri.parse(u.url);
      return await _launcher(uri);
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _life?.dispose();
    _life = null;
    super.dispose();
  }
}
