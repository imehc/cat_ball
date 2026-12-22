/// 语义化版本号（SemVer）解析与比较工具
///
/// 支持解析 `v2.1.0`、`2.1.0+42`、`2.1.0-beta.1` 等常见 Release Tag 格式，
/// 供桌面端与安卓端应用内更新模块比对远端版本号使用。
class SemVer implements Comparable<SemVer> {
  /// 主版本号
  final int major;

  /// 次版本号
  final int minor;

  /// 修订版本号
  final int patch;

  /// 预发布标识（例如 `beta.1`、`rc.2`），正式版为空字符串
  final String preRelease;

  /// 构建元数据（例如 `42`），仅作展示，按 SemVer 2.0 规范不参与优先级比较
  final String buildMetadata;

  const SemVer({
    required this.major,
    required this.minor,
    required this.patch,
    this.preRelease = '',
    this.buildMetadata = '',
  });

  /// 是否为预发布版本
  bool get isPreRelease => preRelease.isNotEmpty;

  static final RegExp _pattern = RegExp(
    r'^[vV]?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z\-\.]+))?(?:\+([0-9A-Za-z\-\.]+))?$',
  );

  /// 尝试从版本字符串解析 [SemVer]，格式不合法时返回 `null`
  static SemVer? tryParse(String raw) {
    final trimmed = raw.trim();
    final match = _pattern.firstMatch(trimmed);
    if (match == null) return null;
    return SemVer(
      major: int.parse(match.group(1)!),
      minor: int.parse(match.group(2)!),
      patch: int.parse(match.group(3)!),
      preRelease: match.group(4) ?? '',
      buildMetadata: match.group(5) ?? '',
    );
  }

  /// 比较两个版本号的新旧：`> 0` 表示当前版本更新，`< 0` 表示更旧，`0` 表示相等
  @override
  int compareTo(SemVer other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);

    // 正式版优先级高于同主次修订号的预发布版（2.0.0 > 2.0.0-beta.1）
    if (preRelease.isEmpty && other.preRelease.isEmpty) return 0;
    if (preRelease.isEmpty) return 1;
    if (other.preRelease.isEmpty) return -1;

    final aParts = preRelease.split('.');
    final bParts = other.preRelease.split('.');
    final maxLen = aParts.length > bParts.length
        ? aParts.length
        : bParts.length;

    for (var i = 0; i < maxLen; i++) {
      if (i >= aParts.length) return -1;
      if (i >= bParts.length) return 1;
      final a = aParts[i];
      final b = bParts[i];
      if (a == b) continue;

      final aNum = int.tryParse(a);
      final bNum = int.tryParse(b);
      if (aNum != null && bNum != null) {
        return aNum.compareTo(bNum);
      }
      // 按 SemVer 规范，纯数字段优先级低于包含字母的段
      if (aNum != null) return -1;
      if (bNum != null) return 1;
      return a.compareTo(b);
    }
    return 0;
  }

  bool operator >(SemVer other) => compareTo(other) > 0;
  bool operator >=(SemVer other) => compareTo(other) >= 0;
  bool operator <(SemVer other) => compareTo(other) < 0;
  bool operator <=(SemVer other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) => other is SemVer && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, preRelease);

  @override
  String toString() {
    final buffer = StringBuffer('$major.$minor.$patch');
    if (preRelease.isNotEmpty) buffer.write('-$preRelease');
    if (buildMetadata.isNotEmpty) buffer.write('+$buildMetadata');
    return buffer.toString();
  }
}
