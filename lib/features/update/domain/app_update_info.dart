import 'package:cat_ball/core/utils/semver_utils.dart';

/// Release 中的单个平台安装包资产元数据
class AppReleaseAsset {
  const AppReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;
}

/// 远端检测到的可用新版本信息
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.tagName,
    required this.releaseNotes,
    required this.htmlUrl,
    this.publishedAt,
    this.matchedAsset,
    this.expectedSha256,
  });

  /// 本地当前版本
  final SemVer currentVersion;

  /// 远端最新版本
  final SemVer latestVersion;

  /// Release Tag 原始名称（如 `v2.1.0`）
  final String tagName;

  /// Markdown 格式的更新日志
  final String releaseNotes;

  /// GitHub Release 网页地址（供 iOS 或无法直接安装时打开）
  final String htmlUrl;

  /// 发布时间
  final DateTime? publishedAt;

  /// 按当前操作系统与架构自动匹配出的安装包资产
  final AppReleaseAsset? matchedAsset;

  /// 可选从 `checksums.txt` 提取的期望 SHA-256 校验值
  final String? expectedSha256;

  /// 是否存在更新版本
  bool get hasUpdate => latestVersion > currentVersion;
}

/// 应用内更新状态机枚举
enum UpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  readyToInstall,
  error,
}

/// 应用内更新 UI 状态快照
class AppUpdateState {
  const AppUpdateState({
    this.status = UpdateStatus.idle,
    this.updateInfo,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.localFilePath,
    this.errorMessage,
  });

  final UpdateStatus status;
  final AppUpdateInfo? updateInfo;
  final int downloadedBytes;
  final int totalBytes;
  final String? localFilePath;
  final String? errorMessage;

  /// 下载进度（0.0 ~ 1.0）
  double get progress =>
      totalBytes > 0 ? (downloadedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

  AppUpdateState copyWith({
    UpdateStatus? status,
    AppUpdateInfo? updateInfo,
    bool clearUpdateInfo = false,
    int? downloadedBytes,
    int? totalBytes,
    String? localFilePath,
    bool clearLocalFilePath = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AppUpdateState(
      status: status ?? this.status,
      updateInfo: clearUpdateInfo ? null : (updateInfo ?? this.updateInfo),
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      localFilePath: clearLocalFilePath
          ? null
          : (localFilePath ?? this.localFilePath),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}
