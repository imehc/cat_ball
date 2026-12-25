import 'dart:io';
import 'dart:typed_data';

import 'package:cat_ball/app/theme/app_theme.dart';
import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:cat_ball/core/storage/attachment_storage.dart';
import 'package:cat_ball/core/storage/preferences_storage.dart';
import 'package:cat_ball/core/utils/semver_utils.dart';
import 'package:cat_ball/core/utils/text_utils.dart';
import 'package:cat_ball/features/chat/domain/message_block.dart';
import 'package:cat_ball/features/chat/domain/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('SemVer 版本解析与比较', () {
    test('支持 v 前缀、预发布标签与构建号解析及大小比较', () {
      final v200 = SemVer.tryParse('v2.0.0')!;
      final v200Beta1 = SemVer.tryParse('2.0.0-beta.1')!;
      final v200Beta2 = SemVer.tryParse('2.0.0-beta.2')!;
      final v200Build = SemVer.tryParse('2.0.0+99')!;
      final v210 = SemVer.tryParse('v2.1.0')!;

      expect(v200 > v200Beta2, isTrue);
      expect(v200Beta2 > v200Beta1, isTrue);
      expect(v200 == v200Build, isTrue);
      expect(v210 > v200, isTrue);
      expect(v200Beta1.isPreRelease, isTrue);
      expect(v200.isPreRelease, isFalse);
      expect(SemVer.tryParse('not-a-version'), isNull);
    });
  });

  group('TextUtils 与 AppLogger 脱敏', () {
    test('轻量 Token 估算、文件大小与时长格式化', () {
      expect(TextUtils.estimateTokens(''), 0);
      expect(TextUtils.estimateTokens('hello world'), greaterThan(0));
      expect(TextUtils.estimateTokens('戈矛跨平台客户端'), greaterThanOrEqualTo(5));
      expect(TextUtils.formatFileSize(512), '512 B');
      expect(TextUtils.formatFileSize(1536), '1.5 KB');
      expect(TextUtils.formatFileSize(2 * 1024 * 1024), '2.0 MB');
      expect(TextUtils.formatDurationMs(650), '650ms');
      expect(TextUtils.formatDurationMs(3450), '3.5s');
      expect(TextUtils.formatDurationMs(75000), '1m 15s');
      expect(
        TextUtils.formatTokensPerSecond(outputTokens: 241, durationMs: 5000),
        '48.2 tok/s',
      );
      expect(
        TextUtils.formatTokensPerSecond(outputTokens: 600, durationMs: 4000),
        '150 tok/s',
      );
      expect(
        TextUtils.formatTokensPerSecond(outputTokens: 0, durationMs: 4000),
        isNull,
      );
    });

    test('日志敏感凭据自动脱敏', () {
      const raw =
          'Authorization: Bearer sk-proj-1234567890abcdef and AIzaSyD1234567890abcdef123456';
      final masked = AppLogger.redact(raw);
      expect(masked, isNot(contains('1234567890abcdef')));
      expect(masked, isNot(contains('AIzaSyD1234567890abcdef123456')));
      expect(masked, contains('***'));
    });
  });

  group('MessageBlock 序列化与纯文本提取', () {
    test('全部块类型往返编解码一致且可正确提取纯文本', () {
      const original = <MessageBlock>[
        ThinkingBlock(text: '思考步骤 A', durationMs: 1800, signature: 'sig-1'),
        TextBlock(text: '最终结论'),
        AttachmentBlock(
          attachmentId: 'att-1',
          fileName: 'diagram.png',
          mimeType: 'image/png',
          sizeBytes: 4096,
        ),
        ToolCallBlock(
          callId: 'call-1',
          toolName: 'web_search',
          argumentsJson: '{"q":"gomao"}',
        ),
        ToolResultBlock(
          callId: 'call-1',
          toolName: 'web_search',
          content: 'ok',
        ),
        CitationBlock(
          title: 'Flutter Docs',
          url: 'https://docs.flutter.dev',
          snippet: 'Adaptive layouts',
        ),
        ErrorBlock(message: 'Rate limit exceeded', code: '429'),
      ];

      final encoded = encodeMessageBlocks(original);
      final decoded = decodeMessageBlocks(encoded);
      expect(decoded, original);

      final plain = extractPlainTextFromBlocks(decoded);
      expect(plain, contains('思考步骤 A'));
      expect(plain, contains('最终结论'));
      expect(plain, contains('diagram.png'));
      expect(plain, contains('Flutter Docs'));
      expect(plain, isNot(contains('{"q":"gomao"}')));
    });

    test('异常 JSON 字符串平滑降级为单文本块而不抛异常', () {
      final decoded = decodeMessageBlocks('{invalid json');
      expect(decoded, [const TextBlock(text: '{invalid json')]);
    });
  });

  group('AttachmentStorage 与 PreferencesStorage', () {
    test('附件落盘、解析路径及孤儿文件清理', () async {
      final tempDir = await Directory.systemTemp.createTemp('gomao_att_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final storage = AttachmentStorage(
        rootDirectoryProvider: () async => tempDir,
      );

      final keepRel = await storage.saveBytes(
        bytes: Uint8List.fromList([1, 2, 3, 4]),
        originalFileName: 'keep.png',
      );
      final orphanRel = await storage.saveBytes(
        bytes: Uint8List.fromList([5, 6, 7]),
        originalFileName: 'orphan.pdf',
      );

      expect(await (await storage.resolveFile(keepRel)).exists(), isTrue);
      expect(await (await storage.resolveFile(orphanRel)).exists(), isTrue);

      final removed = await storage.cleanOrphans({keepRel});
      expect(removed, 1);
      expect(await (await storage.resolveFile(keepRel)).exists(), isTrue);
      expect(await (await storage.resolveFile(orphanRel)).exists(), isFalse);
    });

    test('PreferencesStorage 读写与侧边栏宽度边界约束', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = PreferencesStorage(prefs);

      expect(storage.sidebarWidth, 264.0);
      await storage.setSidebarWidth(999.0);
      expect(storage.sidebarWidth, 360.0);
      await storage.setSidebarWidth(50.0);
      expect(storage.sidebarWidth, 220.0);

      await storage.setLocaleCode('zh');
      expect(storage.localeCode, 'zh');
      await storage.setLocaleCode(null);
      expect(storage.localeCode, isNull);
    });
  });

  group('桌面跨平台路径与字体适配', () {
    test(
      'ChatWorkspace.formatDisplayDirectory 兼容 macOS/Linux HOME 与 Windows USERPROFILE',
      () {
        expect(
          ChatWorkspace.formatDisplayDirectory(
            '/Users/alice/projects/gomao',
            homeOverride: '/Users/alice',
          ),
          '~/projects/gomao',
        );
        // 防止前缀相近的其他用户名被错误折叠
        expect(
          ChatWorkspace.formatDisplayDirectory(
            '/Users/alice2/projects/gomao',
            homeOverride: '/Users/alice',
          ),
          '/Users/alice2/projects/gomao',
        );
        // Windows 路径大小写不敏感匹配与边界检查
        expect(
          ChatWorkspace.formatDisplayDirectory(
            r'c:\Users\Alice\Code\gomao',
            homeOverride: r'C:\Users\alice\',
          ),
          r'~\Code\gomao',
        );
        expect(
          ChatWorkspace.formatDisplayDirectory(
            r'C:\Users\AliceBackup\Code',
            homeOverride: r'C:\Users\Alice',
          ),
          r'C:\Users\AliceBackup\Code',
        );
        expect(AppTheme.monoFontFamily, isNotEmpty);
        expect(AppTheme.monoFontFamilyFallback, isNotEmpty);
      },
    );
  });
}
