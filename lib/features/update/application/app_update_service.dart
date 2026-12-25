import 'dart:io';

import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/core/utils/semver_utils.dart';
import 'package:cat_ball/features/update/domain/app_update_info.dart';
import 'package:cat_ball/protocols/llm_registry.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// 桌面端与安卓应用内更新服务
///
/// 职责涵盖全链路更新闭环：
/// 1. 对接 GitHub Releases API（支持自定义镜像前缀），比对语义化版本；
/// 2. 按运行平台（Android / macOS / Windows / Linux）自动挑选最匹配安装包；
/// 3. 支持解析 `checksums.txt` 并在下载完成后自动执行 SHA-256 完整性校验；
/// 4. 按平台调起原生安装流程（Android `open_filex` 拉起系统安装器、macOS 挂载打开 `.dmg`、
///    Windows 脱离进程启动 `.exe` 安装器、Linux 赋予 `.AppImage` 可执行权限并打开目录）。
class AppUpdateService {
  AppUpdateService({
    required Dio dio,
    this.repoOwner = 'imehc',
    this.repoName = 'cat_ball',
    Future<String> Function()? currentVersionProvider,
  }) : _dio = dio,
       _currentVersionProvider =
           currentVersionProvider ?? _defaultCurrentVersion;

  final Dio _dio;
  final String repoOwner;
  final String repoName;
  final Future<String> Function() _currentVersionProvider;

  static Future<String> _defaultCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version;
    } catch (_) {
      return '2.0.0';
    }
  }

  /// GitHub 仓库页面地址
  String get repositoryUrl => 'https://github.com/$repoOwner/$repoName';

  /// 检查 GitHub Releases 最新版本信息
  Future<AppUpdateInfo> checkForUpdate({String? targetPlatformOverride}) async {
    final currentRaw = await _currentVersionProvider();
    final currentVer =
        SemVer.tryParse(currentRaw) ??
        const SemVer(major: 2, minor: 0, patch: 0);

    final apiUrl =
        'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';
    final Response<Map<String, dynamic>> response;
    try {
      response = await _dio.get<Map<String, dynamic>>(
        apiUrl,
        options: Options(
          receiveTimeout: const Duration(seconds: 20),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'cat-ball-updater',
          },
        ),
      );
    } on DioException catch (err) {
      throw StateError(formatUpdateError(err));
    }

    final data = response.data;
    if (data == null) {
      throw StateError('无法解析远端版本元数据');
    }

    final tagName = (data['tag_name'] as String? ?? '').trim();
    final latestVer = SemVer.tryParse(tagName);
    if (latestVer == null) {
      throw FormatException('远端 Release Tag 格式无效：$tagName');
    }

    final rawAssets = (data['assets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(
          (a) => AppReleaseAsset(
            name: a['name'] as String? ?? '',
            downloadUrl: a['browser_download_url'] as String? ?? '',
            sizeBytes: a['size'] as int? ?? 0,
          ),
        )
        .where((a) => a.name.isNotEmpty && a.downloadUrl.isNotEmpty)
        .toList();

    final platformKey = targetPlatformOverride ?? currentPlatformKey();
    final matched = matchAssetForPlatform(rawAssets, platformKey);

    String? expectedSha256;
    if (matched != null) {
      final checksumAsset = rawAssets.where((a) {
        final lower = a.name.toLowerCase();
        return lower == 'checksums.txt' ||
            lower == 'sha256sums.txt' ||
            lower == '${matched.name.toLowerCase()}.sha256';
      }).firstOrNull;
      if (checksumAsset != null) {
        expectedSha256 = await _fetchExpectedSha256(
          checksumAsset.downloadUrl,
          matched.name,
        );
      }
    }

    return AppUpdateInfo(
      currentVersion: currentVer,
      latestVersion: latestVer,
      tagName: tagName,
      releaseNotes: (data['body'] as String? ?? '').trim(),
      htmlUrl:
          data['html_url'] as String? ??
          'https://github.com/$repoOwner/$repoName/releases/latest',
      publishedAt: DateTime.tryParse(data['published_at'] as String? ?? ''),
      matchedAsset: matched,
      expectedSha256: expectedSha256,
    );
  }

  /// 带实时进度回调下载更新安装包，并在提供 [expectedSha256] 时自动校验文件完整性
  Future<File> downloadAndVerify({
    required AppReleaseAsset asset,
    String? expectedSha256,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
    Directory? downloadDirectory,
  }) async {
    final targetDir =
        downloadDirectory ??
        Directory(
          p.join((await getTemporaryDirectory()).path, 'gomao_updates'),
        );
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final filePath = p.join(targetDir.path, p.basename(asset.name));
    final finalFile = File(filePath);
    // 若本地已缓存完整且通过 SHA-256 校验的安装包，直接复用免去重复下载
    if (await finalFile.exists() &&
        expectedSha256 != null &&
        expectedSha256.trim().isNotEmpty &&
        await verifyFileSha256(finalFile, expectedSha256)) {
      onProgress?.call(asset.sizeBytes, asset.sizeBytes);
      return finalFile;
    }

    final tempFile = File('$filePath.part');
    if (await tempFile.exists()) {
      await tempFile.delete();
    }

    await _dio.download(
      asset.downloadUrl,
      tempFile.path,
      options: Options(receiveTimeout: const Duration(minutes: 10)),
      onReceiveProgress: onProgress,
      cancelToken: cancelToken,
      deleteOnError: true,
    );

    if (expectedSha256 != null && expectedSha256.trim().isNotEmpty) {
      final ok = await verifyFileSha256(tempFile, expectedSha256);
      if (!ok) {
        await tempFile.delete();
        throw StateError('安装包 SHA-256 完整性校验失败，文件可能已损坏，请重新下载');
      }
    }

    if (await finalFile.exists()) {
      await finalFile.delete();
    }
    return tempFile.rename(finalFile.path);
  }

  /// 按当前操作系统执行安装包唤起/安装引导
  Future<void> installDownloadedPackage(
    String filePath, {
    String? fallbackReleaseUrl,
  }) async {
    if (PlatformUtils.isAndroid) {
      final result = await OpenFilex.open(
        filePath,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        throw StateError('无法拉起安卓系统安装器：${result.message}');
      }
      return;
    }

    if (PlatformUtils.isMacOS) {
      // 使用 macOS `open` 命令挂载并打开 .dmg 或解压 .zip
      await Process.run('open', [filePath]);
      return;
    }

    if (PlatformUtils.isWindows) {
      if (filePath.toLowerCase().endsWith('.exe') ||
          filePath.toLowerCase().endsWith('.msix')) {
        await Process.start(
          filePath,
          const [],
          mode: ProcessStartMode.detached,
        );
        // 退出当前进程，避免安装程序覆盖可执行文件时因文件占用失败
        exit(0);
      }
      await Process.run('explorer', [
        '/select,${filePath.replaceAll('/', r'\')}',
      ]);
      return;
    }

    if (PlatformUtils.isLinux) {
      if (filePath.toLowerCase().endsWith('.appimage')) {
        await Process.run('chmod', ['+x', filePath]);
      }
      await Process.run('xdg-open', [p.dirname(filePath)]);
      return;
    }

    // iOS 及其他平台跳转至浏览器 Release 页面
    if (fallbackReleaseUrl != null) {
      final uri = Uri.tryParse(fallbackReleaseUrl);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    }
  }

  /// 返回当前运行平台标准键名（`android` / `macos` / `windows` / `linux` / `ios`）
  static String currentPlatformKey() {
    if (PlatformUtils.isAndroid) return 'android';
    if (PlatformUtils.isMacOS) return 'macos';
    if (PlatformUtils.isWindows) return 'windows';
    if (PlatformUtils.isLinux) return 'linux';
    if (PlatformUtils.isIOS) return 'ios';
    return 'unknown';
  }

  /// 从 Release Assets 列表中按平台优先级精准匹配安装包
  static AppReleaseAsset? matchAssetForPlatform(
    List<AppReleaseAsset> assets,
    String platformKey,
  ) {
    AppReleaseAsset? findFirst(bool Function(String lowerName) predicate) {
      for (final asset in assets) {
        if (predicate(asset.name.toLowerCase())) return asset;
      }
      return null;
    }

    return switch (platformKey) {
      'android' =>
        findFirst((n) => n.endsWith('.apk') && n.contains('arm64')) ??
            findFirst((n) => n.endsWith('.apk')),
      'macos' =>
        findFirst((n) => n.endsWith('.dmg')) ??
            findFirst((n) => n.endsWith('.zip') && n.contains('macos')),
      'windows' =>
        findFirst((n) => n.endsWith('.exe')) ??
            findFirst((n) => n.endsWith('.msix')) ??
            findFirst((n) => n.endsWith('.zip') && n.contains('win')),
      'linux' =>
        findFirst((n) => n.endsWith('.appimage')) ??
            findFirst((n) => n.endsWith('.deb')) ??
            findFirst((n) => n.endsWith('.tar.gz') && n.contains('linux')),
      _ => null,
    };
  }

  /// 解析 `checksums.txt`（格式：`<sha256>  <filename>`）提取目标文件的期望哈希
  static String? parseSha256FromChecksums(String content, String assetName) {
    final target = assetName.toLowerCase();
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final parts = trimmed.split(RegExp(r'\s+'));
      if (parts.length >= 2) {
        final hash = parts.first.toLowerCase();
        final file = parts.last.replaceFirst(RegExp(r'^\*'), '').toLowerCase();
        if ((file == target || file.endsWith('/$target')) &&
            RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
          return hash;
        }
      } else if (parts.length == 1 &&
          RegExp(r'^[0-9a-f]{64}$').hasMatch(parts.first.toLowerCase())) {
        return parts.first.toLowerCase();
      }
    }
    return null;
  }

  /// 计算本地文件 SHA-256 并与期望哈希比对
  static Future<bool> verifyFileSha256(File file, String expectedHex) async {
    final bytes = await file.readAsBytes();
    final digest = sha256.convert(bytes).toString().toLowerCase();
    return digest == expectedHex.trim().toLowerCase();
  }

  /// 将 GitHub API / 下载阶段常见异常归约为简洁可读提示
  static String formatUpdateError(Object error) {
    if (error is DioException) {
      final code = error.response?.statusCode;
      if (code == 404) {
        return '暂未检测到已发布的正式 Release（请确认仓库已公开并至少发布过一个正式版本）';
      }
      if (code == 403 || code == 429) {
        return 'GitHub 接口请求触发频率限制，请稍后再试';
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        return '连接 GitHub 超时，请检查网络或代理设置后重试';
      }
      if (error.type == DioExceptionType.connectionError) {
        return '无法连接到 GitHub，请检查网络连接或代理设置';
      }
      return error.message ?? '更新检查失败，请稍后重试';
    }
    if (error is StateError) return error.message;
    return '$error';
  }

  Future<String?> _fetchExpectedSha256(
    String checksumUrl,
    String assetName,
  ) async {
    try {
      final res = await _dio.get<String>(
        checksumUrl,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      if (res.data == null) return null;
      return parseSha256FromChecksums(res.data!, assetName);
    } catch (err) {
      AppLogger.debug('读取 checksums 文件失败，跳过自动哈希校验: $err');
      return null;
    }
  }
}

/// 应用内更新状态控制器
class AppUpdateController extends Notifier<AppUpdateState> {
  CancelToken? _downloadCancelToken;

  @override
  AppUpdateState build() {
    ref.onDispose(() {
      _downloadCancelToken?.cancel('disposed');
    });
    return const AppUpdateState();
  }

  /// 检查更新（`silent: true` 时会自动跳过用户此前选择“忽略”的版本且不覆盖错误提示）
  Future<AppUpdateInfo?> check({bool silent = false}) async {
    if (!silent) {
      state = state.copyWith(status: UpdateStatus.checking, clearError: true);
    }
    try {
      final prefs = ref.read(preferencesStorageProvider);
      final service = ref.read(appUpdateServiceProvider);
      final info = await service.checkForUpdate();

      if (!info.hasUpdate) {
        state = state.copyWith(
          status: UpdateStatus.upToDate,
          updateInfo: info,
          clearError: true,
        );
        return info;
      }

      if (silent && prefs.ignoredUpdateVersion == info.tagName) {
        return null;
      }

      state = state.copyWith(
        status: UpdateStatus.available,
        updateInfo: info,
        clearError: true,
      );
      return info;
    } catch (err) {
      if (!silent) {
        state = state.copyWith(
          status: UpdateStatus.error,
          errorMessage: AppUpdateService.formatUpdateError(err),
        );
      }
      return null;
    }
  }

  /// 开始下载当前匹配到的安装包并校验
  Future<void> startDownload() async {
    final info = state.updateInfo;
    final asset = info?.matchedAsset;
    if (info == null || asset == null) return;

    _downloadCancelToken?.cancel('restart');
    final cancelToken = CancelToken();
    _downloadCancelToken = cancelToken;

    state = state.copyWith(
      status: UpdateStatus.downloading,
      downloadedBytes: 0,
      totalBytes: asset.sizeBytes,
      clearError: true,
    );

    try {
      final file = await ref
          .read(appUpdateServiceProvider)
          .downloadAndVerify(
            asset: asset,
            expectedSha256: info.expectedSha256,
            cancelToken: cancelToken,
            onProgress: (received, total) {
              state = state.copyWith(
                status: received >= total && total > 0
                    ? UpdateStatus.verifying
                    : UpdateStatus.downloading,
                downloadedBytes: received,
                totalBytes: total > 0 ? total : asset.sizeBytes,
              );
            },
          );
      state = state.copyWith(
        status: UpdateStatus.readyToInstall,
        localFilePath: file.path,
        downloadedBytes: asset.sizeBytes,
        totalBytes: asset.sizeBytes,
      );
    } on DioException catch (err) {
      if (err.type == DioExceptionType.cancel) {
        state = state.copyWith(status: UpdateStatus.available);
      } else {
        state = state.copyWith(
          status: UpdateStatus.error,
          errorMessage: AppUpdateService.formatUpdateError(err),
        );
      }
    } catch (err) {
      state = state.copyWith(
        status: UpdateStatus.error,
        errorMessage: AppUpdateService.formatUpdateError(err),
      );
    }
  }

  /// 取消正在进行的安装包下载
  void cancelDownload() {
    _downloadCancelToken?.cancel('user_cancelled');
  }

  /// 安装已下载的更新包
  Future<void> installNow() async {
    final path = state.localFilePath;
    final info = state.updateInfo;
    if (path == null) return;
    await ref
        .read(appUpdateServiceProvider)
        .installDownloadedPackage(path, fallbackReleaseUrl: info?.htmlUrl);
  }

  /// 忽略当前检测到的版本
  Future<void> ignoreCurrentVersion() async {
    final tag = state.updateInfo?.tagName;
    if (tag != null) {
      await ref.read(preferencesStorageProvider).setIgnoredUpdateVersion(tag);
    }
    state = const AppUpdateState();
  }
}

final appUpdateServiceProvider = Provider<AppUpdateService>(
  (ref) => AppUpdateService(dio: ref.watch(llmDioProvider)),
);

final appUpdateControllerProvider =
    NotifierProvider<AppUpdateController, AppUpdateState>(
      AppUpdateController.new,
    );
