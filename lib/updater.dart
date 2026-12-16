// Update checks and in-app updates.
//
// Official macOS / Windows releases (built with --dart-define=YPM_SPARKLE=true) use
// Sparkle / WinSparkle: periodic background checks, with download, signature verification, install and relaunch in system dialogs.
// Otherwise (Linux, self-built versions) the app checks the latest release on GitHub. When there's a new version,
// Settings → About can download the package for this computer and start the installer, without opening the browser.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:auto_updater/auto_updater.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'l10n/l10n.dart';
import 'net/proxy.dart';
import 'state.dart';
import 'system.dart';
import 'version.dart';

const _repo = 'diwakarsingh07/Yupy';
const _sparkle = bool.fromEnvironment('YPM_SPARKLE');

/// Intel and Windows ARM64 use separate feeds; Apple Silicon and Windows x64
/// keep the existing feed URLs for compatibility with already installed apps.
String appcastFileName(Abi abi) => switch (abi) {
  Abi.macosX64 => 'appcast-macos-x64.xml',
  Abi.macosArm64 => 'appcast-macos.xml',
  Abi.windowsArm64 => 'appcast-windows-arm64.xml',
  _ => 'appcast-windows.xml',
};

class Updater extends ChangeNotifier {
  Updater._();
  static final instance = Updater._();

  static const repoPage = 'https://github.com/$_repo';
  static const releasesPage = 'https://github.com/$_repo/releases';

  /// Auto-update with Sparkle / WinSparkle.
  bool get native => _sparkle && (Platform.isMacOS || Platform.isWindows);

  /// Automatically check for updates (can be turned off in Settings).
  bool autoCheck = true;

  /// The newer version found and its download page; null when there's no update.
  String? latest;
  String? latestPage;
  bool checking = false;

  /// The package for this computer in the latest release, when there is one.
  String? _assetUrl;
  String? _assetName;

  /// True while the update package downloads.
  bool downloading = false;

  /// Download progress, 0 to 1.
  double progress = 0;

  /// Why the last in-app download failed; empty when none.
  String _downloadError = '';

  /// The latest release has a package the app can download for this computer.
  bool get canInstall => (_assetUrl ?? '').isNotEmpty;

  /// Result of the last manual check, shown on the settings page.
  String _statusKind = '';
  String _statusVer = '';

  String statusText(AppLocalizations l) {
    if (downloading) {
      return l.aboutDownloadingUpdate('${(progress * 100).round()}%');
    }
    if (_downloadError.isNotEmpty) {
      return l.updaterDownloadFailed(_downloadError);
    }
    return switch (_statusKind) {
      'checking' => l.aboutChecking,
      'new' => l.updaterNewVersion(_statusVer),
      'upToDate' => l.updaterUpToDate,
      'failed' => l.updaterCheckFailed,
      _ => '',
    };
  }

  Timer? _timer;

  static String get _file => p.join(AppState.supportDir(), 'updater.json');

  Future<void> start() async {
    try {
      final j = jsonDecode(await File(_file).readAsString());
      if (j is Map && j['autoCheck'] is bool) {
        autoCheck = j['autoCheck'] as bool;
      }
    } catch (_) {}
    if (native) {
      await autoUpdater.setFeedURL(
        'https://github.com/$_repo/releases/latest/download/${appcastFileName(Abi.current())}',
      );
      await autoUpdater.setScheduledCheckInterval(autoCheck ? 86400 : 0);
      if (autoCheck) await autoUpdater.checkForUpdates(inBackground: true);
      return;
    }
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!autoCheck) return;
    // Check once shortly after launch, then once a day
    _timer = Timer(const Duration(seconds: 30), () {
      check();
      _timer = Timer.periodic(const Duration(days: 1), (_) => check());
    });
  }

  Future<void> setAutoCheck(bool on) async {
    autoCheck = on;
    notifyListeners();
    try {
      await File(_file).writeAsString(jsonEncode({'autoCheck': on}));
    } catch (_) {}
    if (native) {
      await autoUpdater.setScheduledCheckInterval(on ? 86400 : 0);
    } else {
      _schedule();
    }
  }

  /// Checks for updates. [manual] means the user clicked "Check for updates": Sparkle shows a result dialog.
  Future<void> check({bool manual = false}) async {
    if (native) {
      await autoUpdater.checkForUpdates(inBackground: !manual);
      return;
    }
    if (checking || downloading) return;
    checking = true;
    if (manual) {
      _statusKind = 'checking';
      _downloadError = '';
    }
    notifyListeners();
    try {
      final r = await _latestRelease();
      if (r != null && compareVersions(r.$1, appVersion) > 0) {
        latest = r.$1;
        latestPage = r.$2;
        final pick = _pickAsset(r.$3);
        _assetName = pick?.$1;
        _assetUrl = pick?.$2;
        _statusKind = 'new';
        _statusVer = r.$1;
      } else {
        latest = latestPage = null;
        _assetName = _assetUrl = null;
        _statusKind = 'upToDate';
      }
    } catch (e) {
      _downloadError = '';
      _statusKind = 'failed';
      debugPrint('updater: $e');
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  /// Opens the download page for the new version (or all versions).
  void openDownload() => openExternal(latestPage ?? releasesPage);

  /// Downloads the update package for this computer and starts the installer.
  /// When the release has no matching package, opens the download page instead.
  Future<void> updateNow() async {
    if (downloading) return;
    final url = _assetUrl ?? '';
    if (url.isEmpty) {
      openDownload();
      return;
    }
    downloading = true;
    progress = 0;
    _downloadError = '';
    notifyListeners();
    final proxy = systemProxy();
    final http = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..userAgent = 'Yupy/$appVersion';
    if (proxy != null) http.findProxy = proxy.findProxy;
    IOSink? sink;
    try {
      final dir = await Directory.systemTemp.createTemp('yupy_update_');
      final name = _assetName ?? Uri.parse(url).pathSegments.last;
      final file = File(p.join(dir.path, name.isEmpty ? 'update' : name));
      final req = await http.getUrl(Uri.parse(url));
      req.headers.set('Accept', 'application/octet-stream');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw HttpException('HTTP ${res.statusCode}');
      }
      final total = res.contentLength;
      var got = 0;
      sink = file.openWrite();
      await for (final chunk in res.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) {
          final v = (got / total).clamp(0.0, 1.0);
          if (v == 1 || v - progress >= 0.01) {
            progress = v;
            notifyListeners();
          }
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      progress = 1;
      downloading = false;
      notifyListeners();
      await _install(file.path);
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      downloading = false;
      _downloadError = '$e';
      notifyListeners();
    } finally {
      http.close(force: true);
    }
  }

  /// Starts the downloaded package: runs the Windows installer, opens the macOS disk image,
  /// or opens the folder that holds the file so the user can install it.
  /// The app quits only after the Windows installer process has started.
  static Future<void> _install(String path) async {
    final file = File(path);
    final name = p.basename(path).toLowerCase();
    try {
      if (Platform.isWindows && name.endsWith('-setup.exe')) {
        await Process.start(path, const [], mode: ProcessStartMode.detached);
        // The installer is running now; quit so it can replace the app files.
        exit(0);
      }
      if (Platform.isMacOS && name.endsWith('.dmg')) {
        await Process.start('open', [path], mode: ProcessStartMode.detached);
        return;
      }
      openExternal(file.parent.path);
    } catch (e) {
      debugPrint('updater install: $e');
      openExternal(file.parent.path);
    }
  }

  static String _arch() {
    try {
      if (Platform.isMacOS) {
        return Abi.current() == Abi.macosArm64 ? 'arm64' : 'x64';
      }
      if (Platform.isWindows) {
        return Abi.current() == Abi.windowsArm64 ? 'arm64' : 'x64';
      }
      return Abi.current() == Abi.linuxArm64 ? 'arm64' : 'x64';
    } catch (_) {
      return 'x64';
    }
  }

  /// The package in [assets] that fits this computer: (file name, download URL).
  static (String, String)? _pickAsset(Map<String, String> assets) => pickAsset(
    assets,
    os: Platform.isWindows
        ? 'windows'
        : Platform.isMacOS
        ? 'macos'
        : 'linux',
    arch: _arch(),
  );

  /// Picks the package for [os] ('windows', 'macos' or 'linux') and [arch]
  /// ('x64' or 'arm64'). A package for another system or architecture is never
  /// picked. Matches the release asset names, for example:
  /// `YesPlayMusic-1.0.0-windows-x64-setup.exe`,
  /// `YesPlayMusic-1.0.0-windows-arm64-portable.zip`,
  /// `YesPlayMusic-1.0.0-macos.dmg` (Apple Silicon),
  /// `YesPlayMusic-1.0.0-macos-x64.dmg`,
  /// `YesPlayMusic-1.0.0-linux-x64.tar.gz`.
  static (String, String)? pickAsset(
    Map<String, String> assets, {
    required String os,
    required String arch,
  }) {
    (String, String)? find(RegExp pattern) {
      for (final e in assets.entries) {
        if (pattern.hasMatch(e.key.toLowerCase())) return (e.key, e.value);
      }
      return null;
    }

    if (os == 'windows') {
      if (arch == 'arm64') {
        return find(RegExp('-windows-arm64-setup\\.exe\$')) ??
            find(RegExp('-windows-arm64-portable\\.zip\$'));
      }
      return find(RegExp('-windows-x64-setup\\.exe\$')) ??
          find(RegExp('-windows-x64-portable\\.zip\$'));
    }
    if (os == 'macos') {
      if (arch == 'x64') return find(RegExp('-macos-x64\\.dmg\$'));
      // Apple Silicon disk images have no architecture suffix.
      return find(RegExp('-macos\\.dmg\$'));
    }
    if (arch == 'arm64') return find(RegExp('-linux-arm64\\.tar\\.gz\$'));
    return find(RegExp('-linux-x64\\.tar\\.gz\$'));
  }

  /// The latest stable release on GitHub: (version, page, asset name → URL).
  static Future<(String, String, Map<String, String>)?> _latestRelease() async {
    final proxy = systemProxy();
    final http = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'Yupy/$appVersion';
    if (proxy != null) http.findProxy = proxy.findProxy;
    try {
      final req = await http.getUrl(
        Uri.parse('https://api.github.com/repos/$_repo/releases/latest'),
      );
      req.headers.set('Accept', 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode == 404) return null; // never released yet
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final j = jsonDecode(
        await res
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 30)),
      ) as Map;
      final tag = '${j['tag_name'] ?? ''}';
      if (tag.isEmpty) return null;
      final assets = <String, String>{};
      final list = j['assets'];
      if (list is List) {
        for (final a in list) {
          if (a is! Map) continue;
          final name = '${a['name'] ?? ''}';
          final url = '${a['browser_download_url'] ?? ''}';
          if (name.isNotEmpty && url.isNotEmpty) assets[name] = url;
        }
      }
      return (
        tag.replaceFirst(RegExp(r'^v'), ''),
        '${j['html_url'] ?? releasesPage}',
        assets,
      );
    } finally {
      http.close(force: true);
    }
  }
}
