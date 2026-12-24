import 'dart:convert';
import 'dart:io';

import 'package:cat_ball/app/theme/app_breakpoints.dart';
import 'package:cat_ball/app/theme/app_theme.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/desktop_popup_menu.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 可实时预览的代码产物类型
enum ArtifactPreviewKind {
  /// HTML / CSS / JS 页面、交互与动画
  html,

  /// Mermaid 流程图 / 时序图 / 架构图 / 甘特图等
  mermaid,

  /// SVG 矢量图形
  svg,
}

/// 单个可预览产物载荷（用于桌面端右侧分栏预览抽屉与移动端全屏预览）
@immutable
class ArtifactPreviewPayload {
  const ArtifactPreviewPayload({
    required this.kind,
    required this.code,
    required this.title,
    required this.language,
  });

  final ArtifactPreviewKind kind;
  final String code;
  final String title;
  final String language;

  /// 根据代码块语言标签与正文内容判断是否支持实时预览
  static ArtifactPreviewPayload? tryFromCodeBlock(
    String code,
    String language,
  ) {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return null;
    final lang = language.trim().toLowerCase();
    final lowerHead = trimmed.length > 256
        ? trimmed.substring(0, 256).toLowerCase()
        : trimmed.toLowerCase();

    if (lang == 'mermaid' || lang == 'mmd') {
      return ArtifactPreviewPayload(
        kind: ArtifactPreviewKind.mermaid,
        code: trimmed,
        title: _inferMermaidTitle(trimmed),
        language: 'mermaid',
      );
    }

    if (lang == 'svg' ||
        ((lang.isEmpty || lang == 'xml') && lowerHead.startsWith('<svg'))) {
      return ArtifactPreviewPayload(
        kind: ArtifactPreviewKind.svg,
        code: trimmed,
        title: _extractXmlTitle(trimmed) ?? 'SVG',
        language: 'svg',
      );
    }

    if (lang == 'html' ||
        lang == 'htm' ||
        (lang.isEmpty &&
            (lowerHead.startsWith('<!doctype html') ||
                lowerHead.startsWith('<html')))) {
      return ArtifactPreviewPayload(
        kind: ArtifactPreviewKind.html,
        code: trimmed,
        title: _extractXmlTitle(trimmed) ?? 'HTML',
        language: 'html',
      );
    }

    return null;
  }

  String get badgeLabel => switch (kind) {
    ArtifactPreviewKind.html => 'HTML',
    ArtifactPreviewKind.mermaid => 'Mermaid',
    ArtifactPreviewKind.svg => 'SVG',
  };

  String get defaultFileExtension => switch (kind) {
    ArtifactPreviewKind.html => '.html',
    ArtifactPreviewKind.mermaid => '.mmd',
    ArtifactPreviewKind.svg => '.svg',
  };

  static String? _extractXmlTitle(String raw) {
    final match = RegExp(
      r'<title[^>]*>([\s\S]*?)</title>',
      caseSensitive: false,
    ).firstMatch(raw);
    final extracted = match?.group(1)?.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (extracted == null || extracted.isEmpty) return null;
    return extracted;
  }

  static String _inferMermaidTitle(String raw) {
    final firstLine = raw
        .split('\n')
        .map((l) => l.trim())
        .firstWhere(
          (l) => l.isNotEmpty && !l.startsWith('%%'),
          orElse: () => '',
        )
        .toLowerCase();
    if (firstLine.startsWith('flowchart') || firstLine.startsWith('graph')) {
      return 'Flowchart';
    }
    if (firstLine.startsWith('sequencediagram')) return 'Sequence Diagram';
    if (firstLine.startsWith('classdiagram')) return 'Class Diagram';
    if (firstLine.startsWith('statediagram')) return 'State Diagram';
    if (firstLine.startsWith('erdiagram')) return 'ER Diagram';
    if (firstLine.startsWith('gantt')) return 'Gantt Chart';
    if (firstLine.startsWith('mindmap')) return 'Mindmap';
    if (firstLine.startsWith('pie')) return 'Pie Chart';
    if (firstLine.startsWith('timeline')) return 'Timeline';
    return 'Mermaid';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ArtifactPreviewPayload &&
          kind == other.kind &&
          code == other.code &&
          title == other.title &&
          language == other.language;

  @override
  int get hashCode => Object.hash(kind, code, title, language);
}

/// 桌面端右侧分栏预览抽屉状态（支持 ChatGPT Canvas 风格的折叠 / 展开记忆，不丢当前预览产物）
@immutable
class ArtifactPreviewState {
  const ArtifactPreviewState({this.payload, this.isOpen = false});

  final ArtifactPreviewPayload? payload;
  final bool isOpen;

  bool get hasArtifact => payload != null;
}

/// 桌面端右侧分栏预览抽屉的全局状态控制器
class ActiveArtifactPreviewNotifier extends Notifier<ArtifactPreviewState> {
  @override
  ArtifactPreviewState build() => const ArtifactPreviewState();

  /// 打开或切换到指定产物并展开右侧面板
  void open(ArtifactPreviewPayload payload) {
    state = ArtifactPreviewState(payload: payload, isOpen: true);
  }

  /// 折叠右侧预览面板（保留当前产物，顶部可一键重新展开）
  void collapse() {
    if (!state.isOpen) return;
    state = ArtifactPreviewState(payload: state.payload, isOpen: false);
  }

  /// 重新展开已折叠的右侧预览面板
  void expand() {
    if (state.payload == null || state.isOpen) return;
    state = ArtifactPreviewState(payload: state.payload, isOpen: true);
  }

  /// 若当前右侧预览已绑定同一产物的较早片段，在完整代码就绪后自动无感同步升级
  void syncIfMatching(ArtifactPreviewPayload latest) {
    final current = state.payload;
    if (current == null || current.kind != latest.kind) return;
    if (current.code == latest.code) return;
    if (latest.code.length <= current.code.length) return;
    final prefixLen = current.code.length < 120 ? current.code.length : 120;
    if (prefixLen > 0 &&
        latest.code.startsWith(current.code.substring(0, prefixLen))) {
      state = ArtifactPreviewState(payload: latest, isOpen: state.isOpen);
    }
  }

  /// 切换会话或新建对话时清空右侧预览状态
  void clear() {
    if (state.payload == null && !state.isOpen) return;
    state = const ArtifactPreviewState();
  }
}

final activeArtifactPreviewProvider =
    NotifierProvider<ActiveArtifactPreviewNotifier, ArtifactPreviewState>(
      ActiveArtifactPreviewNotifier.new,
    );

/// 构建可在受限沙盒 WebView 或系统浏览器中直接运行的完整 HTML 文档
String buildPreviewHtmlDocument(
  ArtifactPreviewPayload payload, {
  required bool isDark,
}) {
  final bgHex = isDark ? '#111316' : '#FFFFFF';
  final fgHex = isDark ? '#F1F3F5' : '#14171A';

  switch (payload.kind) {
    case ArtifactPreviewKind.html:
      final lower = payload.code.toLowerCase();
      if (lower.contains('<!doctype') || lower.contains('<html')) {
        return payload.code;
      }
      return '''<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <style>
    *, *::before, *::after { box-sizing: border-box; }
    html, body {
      margin: 0;
      padding: 16px;
      min-height: 100vh;
      background: $bgHex;
      color: $fgHex;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", "Microsoft YaHei UI", sans-serif;
    }
  </style>
</head>
<body>
${payload.code}
</body>
</html>''';

    case ArtifactPreviewKind.svg:
      return '''<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <style>
    html, body {
      margin: 0;
      width: 100%;
      min-height: 100vh;
      display: flex;
      align-items: center;
      justify-content: center;
      padding: 20px;
      box-sizing: border-box;
      background: $bgHex;
    }
    svg { max-width: 100%; height: auto; }
  </style>
</head>
<body>
${payload.code}
</body>
</html>''';

    case ArtifactPreviewKind.mermaid:
      final escapedCodeJson = jsonEncode(payload.code);
      final themeName = isDark ? 'dark' : 'default';
      final errorBg = isDark ? '#2B181A' : '#FEF2F2';
      final errorFg = isDark ? '#FCA5A5' : '#B91C1C';
      return '''<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <style>
    html, body {
      margin: 0;
      padding: 20px;
      min-height: 100vh;
      box-sizing: border-box;
      background: $bgHex;
      color: $fgHex;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", sans-serif;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
    }
    #diagram {
      width: 100%;
      display: flex;
      justify-content: center;
      overflow: auto;
    }
    #diagram svg {
      max-width: 100%;
      height: auto;
    }
    #status {
      font-size: 13px;
      opacity: 0.65;
    }
    #error {
      display: none;
      max-width: 640px;
      width: 100%;
      padding: 14px 16px;
      border-radius: 10px;
      background: $errorBg;
      color: $errorFg;
      font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
      font-size: 12px;
      white-space: pre-wrap;
      line-height: 1.5;
    }
  </style>
</head>
<body>
  <div id="status">Rendering Mermaid diagram...</div>
  <div id="diagram"></div>
  <pre id="error"></pre>
  <script>
    const MERMAID_SOURCE = $escapedCodeJson;
    function showError(msg) {
      document.getElementById('status').style.display = 'none';
      const el = document.getElementById('error');
      el.style.display = 'block';
      el.textContent = String(msg || 'Mermaid render error');
    }
    async function renderDiagram() {
      try {
        window.mermaid.initialize({
          startOnLoad: false,
          theme: '$themeName',
          securityLevel: 'strict',
          fontFamily: '-apple-system, BlinkMacSystemFont, "PingFang SC", "Segoe UI", sans-serif',
        });
        const { svg } = await window.mermaid.render('gomao_mmd_' + Date.now(), MERMAID_SOURCE);
        document.getElementById('status').style.display = 'none';
        document.getElementById('diagram').innerHTML = svg;
      } catch (err) {
        showError(err && err.message ? err.message : err);
      }
    }
    function loadScript(urls, idx) {
      if (idx >= urls.length) {
        showError('Unable to load mermaid.js renderer (please check network connection).');
        return;
      }
      const s = document.createElement('script');
      s.src = urls[idx];
      s.onload = renderDiagram;
      s.onerror = () => loadScript(urls, idx + 1);
      document.head.appendChild(s);
    }
    loadScript([
      'https://cdn.jsdelivr.net/npm/mermaid@10.9.3/dist/mermaid.min.js',
      'https://cdnjs.cloudflare.com/ajax/libs/mermaid/10.9.3/mermaid.min.js',
    ], 0);
  </script>
</body>
</html>''';
  }
}

/// 在移动端或窄屏上以全屏原生模态页打开产物预览
Future<void> showArtifactPreviewModal(
  BuildContext context,
  ArtifactPreviewPayload payload,
) {
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(context, rootNavigator: true).push<void>(
    CupertinoPageRoute<void>(
      fullscreenDialog: true,
      builder: (routeCtx) => CupertinoPageScaffold(
        backgroundColor: routeCtx.tokens.canvas,
        child: SafeArea(
          child: ArtifactPreviewPanel(
            payload: payload,
            isModal: true,
            onClose: () => Navigator.of(routeCtx).pop(),
          ),
        ),
      ),
    ),
  );
}

enum _PreviewModeTab { preview, code }

/// ChatGPT Canvas / Claude Artifacts 风格分栏实时预览工作台（支持桌面端右侧分栏与移动端全屏复用）
class ArtifactPreviewPanel extends HookWidget {
  const ArtifactPreviewPanel({
    super.key,
    required this.payload,
    required this.onClose,
    this.isModal = false,
  });

  final ArtifactPreviewPayload payload;
  final VoidCallback onClose;
  final bool isModal;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final isDark = context.isDark;

    final activeTab = useState(_PreviewModeTab.preview);
    final reloadNonce = useState(0);
    final copied = useState(false);

    // 切换不同产物时自动回到预览态并重置重载计数
    useEffect(() {
      activeTab.value = _PreviewModeTab.preview;
      reloadNonce.value = 0;
      return null;
    }, [payload]);

    final supportsEmbeddedWebView =
        PlatformUtils.isMacOS || PlatformUtils.isMobile;
    final badgeColor = switch (payload.kind) {
      ArtifactPreviewKind.html => const Color(0xFFEA580C),
      ArtifactPreviewKind.mermaid => const Color(0xFF7C3AED),
      ArtifactPreviewKind.svg => const Color(0xFF0D9488),
    };

    Future<void> handleCopyCode() async {
      await Clipboard.setData(ClipboardData(text: payload.code));
      copied.value = true;
      if (context.mounted) {
        GomaoToast.show(
          context,
          l10n.codeCopied,
          icon: CupertinoIcons.checkmark_alt,
        );
      }
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (context.mounted) copied.value = false;
      });
    }

    Future<void> handleOpenInBrowser() async {
      try {
        final tempDir = await getTemporaryDirectory();
        final previewDir = Directory(p.join(tempDir.path, 'gomao_previews'));
        await previewDir.create(recursive: true);
        final ext = payload.kind == ArtifactPreviewKind.svg ? '.svg' : '.html';
        final stamp = DateTime.now().millisecondsSinceEpoch;
        final file = File(p.join(previewDir.path, 'preview_$stamp$ext'));
        final fileContent = payload.kind == ArtifactPreviewKind.svg
            ? payload.code
            : buildPreviewHtmlDocument(payload, isDark: isDark);
        await file.writeAsString(fileContent);

        if (PlatformUtils.isMacOS) {
          await Process.run('open', [file.path]);
        } else if (PlatformUtils.isWindows) {
          await Process.run('cmd', [
            '/c',
            'start',
            '',
            file.path.replaceAll('/', r'\'),
          ]);
        } else if (PlatformUtils.isLinux) {
          await Process.run('xdg-open', [file.path]);
        } else {
          await launchUrl(
            Uri.file(file.path),
            mode: LaunchMode.externalApplication,
          );
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      }
    }

    Future<void> handleExportFile() async {
      final safeBase = payload.title
          .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]'), '_')
          .trim();
      final baseName = safeBase.isEmpty ? 'artifact' : safeBase;
      final ext = payload.kind == ArtifactPreviewKind.mermaid
          ? '.mmd'
          : payload.defaultFileExtension;
      final fileName = baseName.toLowerCase().endsWith(ext)
          ? baseName
          : '$baseName$ext';
      final bytes = Uint8List.fromList(utf8.encode(payload.code));

      try {
        if (PlatformUtils.isDesktop) {
          final saved = await FilePicker.saveFile(
            fileName: fileName,
            bytes: bytes,
          );
          if (saved != null && context.mounted) {
            GomaoToast.show(
              context,
              l10n.artifactSavedToast,
              icon: CupertinoIcons.checkmark_alt,
            );
          }
          return;
        }
        final docDir = await getApplicationDocumentsDirectory();
        final exportDir = Directory(p.join(docDir.path, 'exports'));
        await exportDir.create(recursive: true);
        final file = File(p.join(exportDir.path, fileName));
        await file.writeAsBytes(bytes);
        final result = await SharePlus.instance.share(
          ShareParams(files: [XFile(file.path)], text: fileName),
        );
        if (result.status == ShareResultStatus.success && context.mounted) {
          GomaoToast.show(
            context,
            l10n.artifactSavedToast,
            icon: CupertinoIcons.checkmark_alt,
          );
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      }
    }

    Widget buildPreviewContent() {
      if (activeTab.value == _PreviewModeTab.code) {
        return _ArtifactCodeView(
          code: payload.code,
          language: payload.kind == ArtifactPreviewKind.mermaid
              ? 'markdown'
              : 'xml',
        );
      }

      if (payload.kind == ArtifactPreviewKind.svg) {
        return _NativeSvgPreviewCanvas(
          key: ValueKey('svg_${payload.hashCode}_${reloadNonce.value}'),
          svgCode: payload.code,
        );
      }
      if (supportsEmbeddedWebView) {
        final htmlDoc = buildPreviewHtmlDocument(payload, isDark: isDark);
        return _SandboxedWebViewCanvas(
          key: ValueKey(
            'wv_${payload.hashCode}_${isDark ? 'd' : 'l'}_${reloadNonce.value}',
          ),
          htmlDocument: htmlDoc,
          isDark: isDark,
        );
      }
      return _UnsupportedWebViewFallback(
        onOpenInBrowser: handleOpenInBrowser,
        onViewCode: () => activeTab.value = _PreviewModeTab.code,
      );
    }

    return Container(
      color: tokens.canvas,
      child: Column(
        children: [
          // 顶部工具栏（与主对话区 DesktopTitleBar 等高对齐，保证 0.6px 细底线完美贯通）
          Container(
            height: isModal ? 48 : AppBreakpoints.desktopTitleBarHeight,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: tokens.canvas,
              border: Border(
                bottom: BorderSide(color: tokens.borderSubtle, width: 0.6),
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: isDark ? 0.2 : 0.12),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: badgeColor.withValues(alpha: isDark ? 0.4 : 0.28),
                      width: 0.7,
                    ),
                  ),
                  child: Text(
                    payload.badgeLabel,
                    style: TextStyle(
                      color: badgeColor,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    payload.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: CupertinoSlidingSegmentedControl<_PreviewModeTab>(
                    groupValue: activeTab.value,
                    padding: const EdgeInsets.all(2),
                    onValueChanged: (v) {
                      if (v != null) activeTab.value = v;
                    },
                    children: {
                      _PreviewModeTab.preview: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Text(
                          l10n.artifactPreviewTab,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                      _PreviewModeTab.code: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Text(
                          l10n.artifactCodeTab,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                    },
                  ),
                ),
                const SizedBox(width: 6),
                if (activeTab.value == _PreviewModeTab.preview)
                  DesktopIconButton(
                    icon: CupertinoIcons.refresh,
                    size: 28,
                    iconSize: 14.5,
                    semanticLabel: l10n.artifactRefreshTooltip,
                    onTap: () => reloadNonce.value++,
                  ),
                if (PlatformUtils.isDesktop)
                  DesktopIconButton(
                    icon: CupertinoIcons.arrow_up_right_square,
                    size: 28,
                    iconSize: 14.5,
                    semanticLabel: l10n.artifactOpenInBrowserTooltip,
                    onTap: handleOpenInBrowser,
                  ),
                DesktopIconButton(
                  icon: copied.value
                      ? CupertinoIcons.checkmark_alt
                      : CupertinoIcons.doc_on_doc,
                  size: 28,
                  iconSize: 14.5,
                  color: copied.value ? tokens.success : null,
                  semanticLabel: l10n.copy,
                  onTap: handleCopyCode,
                ),
                DesktopIconButton(
                  icon: CupertinoIcons.arrow_down_to_line,
                  size: 28,
                  iconSize: 14.5,
                  semanticLabel: l10n.artifactDownloadTooltip,
                  onTap: handleExportFile,
                ),
                DesktopIconButton(
                  icon: isModal
                      ? CupertinoIcons.xmark
                      : CupertinoIcons.sidebar_right,
                  size: 28,
                  iconSize: 15.5,
                  semanticLabel: l10n.close,
                  onTap: onClose,
                ),
              ],
            ),
          ),
          Expanded(child: buildPreviewContent()),
        ],
      ),
    );
  }
}

/// 受限沙盒内嵌 WebView 渲染器（macOS / iOS 使用 WKWebView，Android 使用原生 WebView）
class _SandboxedWebViewCanvas extends StatefulWidget {
  const _SandboxedWebViewCanvas({
    super.key,
    required this.htmlDocument,
    required this.isDark,
  });

  final String htmlDocument;
  final bool isDark;

  @override
  State<_SandboxedWebViewCanvas> createState() =>
      _SandboxedWebViewCanvasState();
}

class _SandboxedWebViewCanvasState extends State<_SandboxedWebViewCanvas> {
  WebViewController? _controller;
  bool _loading = true;
  String? _initError;

  @override
  void initState() {
    super.initState();
    _initController();
  }

  void _initController() {
    try {
      final ctrl = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageFinished: (_) {
              if (mounted && _loading) {
                setState(() => _loading = false);
              }
            },
            onWebResourceError: (_) {
              if (mounted && _loading) {
                setState(() => _loading = false);
              }
            },
            onNavigationRequest: (request) {
              final url = request.url;
              // 仅允许内联文档与沙盒内资源，防止点击页面链接劫持预览框；外部链接交给系统浏览器打开
              if (url == 'about:blank' ||
                  url.startsWith('data:') ||
                  url.startsWith('blob:')) {
                return NavigationDecision.navigate;
              }
              final uri = Uri.tryParse(url);
              if (uri != null &&
                  (uri.scheme == 'http' || uri.scheme == 'https')) {
                launchUrl(uri, mode: LaunchMode.externalApplication);
              }
              return NavigationDecision.prevent;
            },
          ),
        );

      // macOS WKWebView 的 setBackgroundColor 尚未实现，仅在 iOS / Android 调用避免 UnimplementedError
      if (!PlatformUtils.isMacOS) {
        try {
          ctrl.setBackgroundColor(
            widget.isDark ? const Color(0xFF111316) : const Color(0xFFFFFFFF),
          );
        } catch (_) {}
      }

      ctrl.loadHtmlString(widget.htmlDocument);
      _controller = ctrl;
    } catch (err) {
      _initError = '$err';
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    if (_initError != null || _controller == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _initError ?? 'WebView unavailable',
            textAlign: TextAlign.center,
            style: TextStyle(color: tokens.textSecondary, fontSize: 13),
          ),
        ),
      );
    }

    return Stack(
      children: [
        Positioned.fill(child: WebViewWidget(controller: _controller!)),
        if (_loading)
          Positioned(
            top: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: tokens.surface.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(AppTokens.radiusPill),
                border: Border.all(color: tokens.borderSubtle, width: 0.7),
              ),
              child: const CupertinoActivityIndicator(radius: 7),
            ),
          ),
      ],
    );
  }
}

/// 纯 Flutter 矢量 SVG 实时渲染画布（支持滚轮/双指缩放与平移，全平台开箱可用）
class _NativeSvgPreviewCanvas extends StatelessWidget {
  const _NativeSvgPreviewCanvas({super.key, required this.svgCode});

  final String svgCode;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      width: double.infinity,
      height: double.infinity,
      color: tokens.surfaceSecondary.withValues(alpha: 0.45),
      child: InteractiveViewer(
        minScale: 0.4,
        maxScale: 6.0,
        boundaryMargin: const EdgeInsets.all(80),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SvgPicture.string(
              svgCode,
              fit: BoxFit.contain,
              placeholderBuilder: (_) => const CupertinoActivityIndicator(),
            ),
          ),
        ),
      ),
    );
  }
}

/// Windows / Linux 暂未接入内嵌 WebView 时的优雅降级面板
class _UnsupportedWebViewFallback extends StatelessWidget {
  const _UnsupportedWebViewFallback({
    required this.onOpenInBrowser,
    required this.onViewCode,
  });

  final VoidCallback onOpenInBrowser;
  final VoidCallback onViewCode;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                CupertinoIcons.globe,
                size: 32,
                color: tokens.accent,
              ),
              const SizedBox(height: 12),
              Text(
                l10n.artifactWebViewFallbackTitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.artifactWebViewFallbackSubtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 13,
                  height: 1.5,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  CupertinoButton(
                    color: tokens.accent,
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 9,
                    ),
                    onPressed: onOpenInBrowser,
                    child: Text(
                      l10n.artifactOpenInBrowserTooltip,
                      style: TextStyle(
                        color: tokens.onAccent,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  CupertinoButton(
                    color: tokens.surfaceSecondary,
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    onPressed: onViewCode,
                    child: Text(
                      l10n.artifactCodeTab,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 预览面板内的语法高亮源码视图（支持 HTML 内嵌 `<style>` CSS 与 `<script>` JS 跨行分区着色，并按可视行懒加载）
class _ArtifactCodeView extends StatefulWidget {
  const _ArtifactCodeView({required this.code, required this.language});

  final String code;
  final String language;

  @override
  State<_ArtifactCodeView> createState() => _ArtifactCodeViewState();
}

class _ArtifactCodeViewState extends State<_ArtifactCodeView> {
  final ScrollController _vScroll = ScrollController();
  late List<String> _lines;
  late List<String> _lineLanguages;

  @override
  void initState() {
    super.initState();
    _prepareLines();
  }

  @override
  void didUpdateWidget(covariant _ArtifactCodeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.code != widget.code ||
        oldWidget.language != widget.language) {
      _prepareLines();
    }
  }

  /// 为每行标注准确高亮语言（HTML 文档自动识别 `<style>` 内为 CSS、`<script>` 内为 JavaScript）
  void _prepareLines() {
    _lines = widget.code.replaceAll('\r\n', '\n').split('\n');
    if (widget.language != 'xml') {
      _lineLanguages = List<String>.filled(_lines.length, widget.language);
      return;
    }
    final langs = List<String>.filled(_lines.length, 'xml');
    var inStyle = false;
    var inScript = false;
    for (var i = 0; i < _lines.length; i++) {
      final lower = _lines[i].toLowerCase();
      if (inStyle) {
        if (lower.contains('</style')) {
          langs[i] = 'xml';
          inStyle = false;
        } else {
          langs[i] = 'css';
        }
      } else if (inScript) {
        if (lower.contains('</script')) {
          langs[i] = 'xml';
          inScript = false;
        } else {
          langs[i] = 'javascript';
        }
      } else {
        langs[i] = 'xml';
        if (lower.contains('<style') && !lower.contains('</style')) {
          inStyle = true;
        } else if (lower.contains('<script') && !lower.contains('</script')) {
          inScript = true;
        }
      }
    }
    _lineLanguages = langs;
  }

  @override
  void dispose() {
    _vScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final isDark = context.isDark;
    final theme = isDark
        ? PreConfig.darkConfig.theme
        : const PreConfig().theme;
    final digits = _lines.length.toString().length.clamp(2, 5);
    final gutterW = (digits * 7.4 + 14.0).clamp(32.0, 56.0);
    // 注意：此处不设 color，避免 highLightSpans 内部 `nodeStyle.merge(textStyle)` 覆盖掉语法高亮颜色；
    // 未命中任何 token 的普通文字由 styleNotMatched 与外层 TextSpan 统一承接 tokens.textPrimary。
    final highlightFontStyle = TextStyle(
      fontSize: 12.5,
      height: 1.5,
      fontFamily: AppTheme.monoFontFamily,
      fontFamilyFallback: AppTheme.monoFontFamilyFallback,
      decoration: TextDecoration.none,
    );
    final fallbackCodeStyle = highlightFontStyle.copyWith(
      color: tokens.textPrimary,
    );
    final gutterStyle = TextStyle(
      color: tokens.textTertiary,
      fontSize: 11.5,
      height: 1.5,
      fontFamily: AppTheme.monoFontFamily,
      fontFamilyFallback: AppTheme.monoFontFamilyFallback,
      fontFeatures: const [FontFeature.tabularFigures()],
      decoration: TextDecoration.none,
    );

    return Container(
      color: tokens.codeBackground,
      child: CupertinoScrollbar(
        controller: _vScroll,
        child: ListView.builder(
          controller: _vScroll,
          padding: const EdgeInsets.symmetric(vertical: 12),
          itemCount: _lines.length,
          itemBuilder: (_, i) {
            final line = _lines[i];
            final spans = line.trim().isEmpty
                ? [
                    TextSpan(
                      text: line.isEmpty ? ' ' : line,
                      style: fallbackCodeStyle,
                    ),
                  ]
                : highLightSpans(
                    line,
                    language: _lineLanguages[i],
                    theme: theme,
                    textStyle: highlightFontStyle,
                    styleNotMatched: fallbackCodeStyle,
                  );
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 0.5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: gutterW,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Text(
                          '${i + 1}',
                          textAlign: TextAlign.right,
                          style: gutterStyle,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 18),
                      child: Text.rich(
                        TextSpan(style: fallbackCodeStyle, children: spans),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
