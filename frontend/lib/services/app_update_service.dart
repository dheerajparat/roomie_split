import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/constants.dart';

class AppUpdateInfo {
  final String tagName;
  final String version;
  final int? buildNumber;
  final String title;
  final String releaseNotes;
  final String htmlUrl;
  final String? apkDownloadUrl;
  final String? apkFileName;
  final int? apkSizeBytes;
  final DateTime? publishedAt;

  const AppUpdateInfo({
    required this.tagName,
    required this.version,
    this.buildNumber,
    required this.title,
    required this.releaseNotes,
    required this.htmlUrl,
    this.apkDownloadUrl,
    this.apkFileName,
    this.apkSizeBytes,
    this.publishedAt,
  });

  String get formattedSize {
    final bytes = apkSizeBytes;
    if (bytes == null || bytes <= 0) return '';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

class AppUpdateService extends GetxService {
  static const _channel = MethodChannel('com.roomiesplit.roomie_split/app_updater');
  static const _skippedTagPrefKey = 'skipped_github_release_tag';

  final Dio _dio;
  bool _promptedThisSession = false;
  CancelToken? _activeCancelToken;

  final RxBool isChecking = false.obs;
  final RxBool isDownloading = false.obs;
  final RxBool needsInstallPermission = false.obs;
  final RxDouble downloadProgress = 0.0.obs;
  final RxInt downloadedBytes = 0.obs;
  final RxInt totalBytes = 0.obs;
  final RxnString errorMessage = RxnString();
  final RxnString downloadedApkPath = RxnString();
  final Rxn<AppUpdateInfo> availableUpdate = Rxn<AppUpdateInfo>();
  final RxString currentVersion = AppConstants.appVersion.obs;
  final RxInt currentBuildNumber = AppConstants.appBuildNumber.obs;
  String? _cacheDirPath;

  AppUpdateService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 120),
              headers: const {
                'Accept': 'application/vnd.github+json',
                'X-GitHub-Api-Version': '2022-11-28',
              },
            ),
          );

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static String get latestReleaseApiUrl =>
      'https://api.github.com/repos/${AppConstants.githubRepoOwner}/${AppConstants.githubRepoName}/releases/latest';

  /// Parse a version string such as `v1.0.4`, `1.0.4+5`, or `release-1.2.0`.
  static ({List<int> parts, int? build}) parseVersion(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final match = RegExp(r'(\d+(?:\.\d+)*)(?:\+(\d+))?').firstMatch(cleaned);
    if (match == null) {
      return (parts: const [0, 0, 0], build: null);
    }
    final nums = match
        .group(1)!
        .split('.')
        .map((s) => int.tryParse(s) ?? 0)
        .toList();
    while (nums.length < 3) {
      nums.add(0);
    }
    final build = match.group(2) != null ? int.tryParse(match.group(2)!) : null;
    return (parts: nums, build: build);
  }

  /// Returns true when [remoteTag] represents a newer release than [localVersion].
  static bool isNewerVersion(
    String remoteTag,
    String localVersion, {
    int? localBuild,
  }) {
    final remote = parseVersion(remoteTag);
    final local = parseVersion(localVersion);
    final maxLen = remote.parts.length > local.parts.length
        ? remote.parts.length
        : local.parts.length;

    for (var i = 0; i < maxLen; i++) {
      final r = i < remote.parts.length ? remote.parts[i] : 0;
      final l = i < local.parts.length ? local.parts[i] : 0;
      if (r > l) return true;
      if (r < l) return false;
    }

    if (remote.build != null && localBuild != null) {
      return remote.build! > localBuild;
    }
    return false;
  }

  Future<void> refreshInstalledAppInfo() async {
    if (!_isAndroid) return;
    try {
      final info = await _channel.invokeMapMethod<String, dynamic>('getAppInfo');
      if (info == null) return;
      final vName = info['versionName']?.toString().trim();
      final vCode = info['versionCode'];
      final cacheDir = info['cacheDir']?.toString();
      if (vName != null && vName.isNotEmpty) {
        currentVersion.value = vName;
      }
      if (vCode is int) {
        currentBuildNumber.value = vCode;
      } else if (vCode is num) {
        currentBuildNumber.value = vCode.toInt();
      }
      if (cacheDir != null && cacheDir.isNotEmpty) {
        _cacheDirPath = cacheDir;
      }
    } catch (_) {
      // Safe fallback to compile-time AppConstants when channel is unavailable (e.g., tests).
    }
  }

  AppUpdateInfo? parseGitHubReleaseJson(Map<String, dynamic> data) {
    if (data['draft'] == true || data['prerelease'] == true) {
      return null;
    }
    final tagName = (data['tag_name'] ?? '').toString().trim();
    if (tagName.isEmpty) return null;

    final parsed = parseVersion(tagName);
    final versionLabel = parsed.parts.take(3).join('.');
    final rawAssets = (data['assets'] as List?) ?? const [];
    String? apkUrl;
    String? apkName;
    int? apkSize;

    for (final raw in rawAssets) {
      if (raw is! Map) continue;
      final name = (raw['name'] ?? '').toString();
      final url = (raw['browser_download_url'] ?? '').toString();
      if (name.toLowerCase().endsWith('.apk') && url.isNotEmpty) {
        apkUrl = url;
        apkName = name;
        final sizeVal = raw['size'];
        apkSize = sizeVal is num ? sizeVal.toInt() : null;
        break;
      }
    }

    return AppUpdateInfo(
      tagName: tagName,
      version: versionLabel,
      buildNumber: parsed.build,
      title: (data['name'] ?? tagName).toString().trim(),
      releaseNotes: (data['body'] ?? '').toString().trim(),
      htmlUrl: (data['html_url'] ?? '').toString(),
      apkDownloadUrl: apkUrl,
      apkFileName: apkName,
      apkSizeBytes: apkSize,
      publishedAt: data['published_at'] != null
          ? DateTime.tryParse(data['published_at'].toString())
          : null,
    );
  }

  Future<AppUpdateInfo?> checkForUpdates({bool manual = false}) async {
    if (isChecking.value) return availableUpdate.value;
    if (!manual && _promptedThisSession) return null;

    isChecking.value = true;
    errorMessage.value = null;

    try {
      await refreshInstalledAppInfo();
      final response = await _dio.get(latestReleaseApiUrl);
      final data = response.data;
      if (data is! Map) {
        if (manual) {
          errorMessage.value = 'Unexpected response from GitHub Releases.';
        }
        return null;
      }

      final release = parseGitHubReleaseJson(Map<String, dynamic>.from(data));
      if (release == null) {
        availableUpdate.value = null;
        return null;
      }

      final newer = isNewerVersion(
        release.tagName,
        currentVersion.value,
        localBuild: currentBuildNumber.value,
      );
      if (!newer) {
        availableUpdate.value = null;
        return null;
      }

      if (!manual) {
        final prefs = await SharedPreferences.getInstance();
        final skippedTag = prefs.getString(_skippedTagPrefKey);
        if (skippedTag == release.tagName) {
          return null;
        }
        _promptedThisSession = true;
      }

      availableUpdate.value = release;
      return release;
    } catch (e) {
      if (manual) {
        errorMessage.value = 'Could not check GitHub Releases: $e';
      }
      return null;
    } finally {
      isChecking.value = false;
    }
  }

  Future<void> skipVersion(String tagName) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_skippedTagPrefKey, tagName);
    availableUpdate.value = null;
  }

  Future<void> clearSkippedVersion() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_skippedTagPrefKey);
  }

  Future<String?> _prepareUpdateFilePath(AppUpdateInfo info) async {
    await refreshInstalledAppInfo();
    final baseCache = _cacheDirPath ?? Directory.systemTemp.path;
    final updatesDir = Directory('$baseCache/updates');
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    } else {
      // Clean previously downloaded APKs to avoid bloating app cache.
      await for (final entity in updatesDir.list()) {
        if (entity is File && entity.path.endsWith('.apk')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }
    final safeTag = info.tagName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return '${updatesDir.path}/roomie_split_$safeTag.apk';
  }

  Future<bool> downloadAndInstall(AppUpdateInfo info) async {
    errorMessage.value = null;
    needsInstallPermission.value = false;

    final downloadUrl = info.apkDownloadUrl;
    if (!_isAndroid || downloadUrl == null || downloadUrl.isEmpty) {
      final target = Uri.tryParse(
        downloadUrl?.isNotEmpty == true ? downloadUrl! : info.htmlUrl,
      );
      if (target != null) {
        return launchUrl(target, mode: LaunchMode.externalApplication);
      }
      errorMessage.value = 'No downloadable release package was found.';
      return false;
    }

    isDownloading.value = true;
    downloadProgress.value = 0.0;
    downloadedBytes.value = 0;
    totalBytes.value = info.apkSizeBytes ?? 0;

    final cancelToken = CancelToken();
    _activeCancelToken = cancelToken;

    try {
      final apkPath = await _prepareUpdateFilePath(info);
      if (apkPath == null) {
        errorMessage.value = 'Could not prepare storage for the update.';
        return false;
      }

      await _dio.download(
        downloadUrl,
        apkPath,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          downloadedBytes.value = received;
          if (total > 0) {
            totalBytes.value = total;
            downloadProgress.value = (received / total).clamp(0.0, 1.0);
          } else if ((info.apkSizeBytes ?? 0) > 0) {
            downloadProgress.value = (received / info.apkSizeBytes!).clamp(
              0.0,
              1.0,
            );
          }
        },
      );

      final file = File(apkPath);
      if (!await file.exists() || await file.length() <= 0) {
        errorMessage.value = 'Downloaded APK file is empty or corrupted.';
        return false;
      }

      downloadedApkPath.value = apkPath;
      downloadProgress.value = 1.0;
      return await triggerDownloadedApkInstall();
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        errorMessage.value = 'Update download cancelled.';
      } else {
        errorMessage.value = 'Download failed: ${e.message ?? 'Network error'}';
      }
      return false;
    } catch (e) {
      errorMessage.value = 'Update failed: $e';
      return false;
    } finally {
      isDownloading.value = false;
      _activeCancelToken = null;
    }
  }

  Future<bool> triggerDownloadedApkInstall() async {
    final path = downloadedApkPath.value;
    if (path == null || !_isAndroid) return false;

    try {
      final allowed =
          await _channel.invokeMethod<bool>('canRequestPackageInstalls') ??
          true;
      if (!allowed) {
        needsInstallPermission.value = true;
        return false;
      }

      final res = await _channel.invokeMapMethod<String, dynamic>('installApk', {
        'path': path,
      });
      final started = res?['started'] == true;
      final needsPerm = res?['needsPermission'] == true;
      needsInstallPermission.value = needsPerm;
      return started;
    } on PlatformException catch (e) {
      errorMessage.value = e.message ?? 'Could not launch Android installer.';
      return false;
    }
  }

  Future<void> openInstallPermissionSettings() async {
    if (!_isAndroid) return;
    await _channel.invokeMethod('openInstallPermissionSettings');
  }

  void cancelDownload() {
    _activeCancelToken?.cancel('Cancelled by user');
  }
}
