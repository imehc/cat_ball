import 'dart:convert';
import 'dart:io';

import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/storage/attachment_storage.dart';
import 'package:cat_ball/core/storage/secure_storage.dart';
import 'package:cat_ball/features/attachments/application/file_processor.dart';
import 'package:cat_ball/features/chat/application/chat_controller.dart';
import 'package:cat_ball/features/chat/application/conversation_providers.dart';
import 'package:cat_ball/features/chat/application/voice_and_export_service.dart';
import 'package:cat_ball/features/chat/domain/message_block.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/protocols/llm_registry.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

class _CaptureAdapter extends LlmProtocolAdapter {
  LlmChatRequest? captured;

  @override
  LlmProtocolType get protocolType => LlmProtocolType.openaiChat;

  @override
  Future<List<RemoteModelInfo>> listModels({
    required LlmProviderConfig config,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Stream<LlmStreamEvent> streamChat({
    required LlmProviderConfig config,
    required LlmChatRequest request,
    CancelToken? cancelToken,
  }) async* {
    if (request.maxOutputTokens != 48) {
      captured = request;
    }
    yield const ContentDeltaEvent('已收到附件');
    yield const DoneEvent(finishReason: 'stop');
  }
}

void main() {
  group('AttachmentFileProcessor 多模态与文档管线', () {
    test('超大尺寸图片自动等比缩放至 <= 1920px 并转为 JPEG', () {
      final largeImg = img.Image(width: 2400, height: 1200);
      img.fill(largeImg, color: img.ColorRgb8(14, 138, 125));
      final pngBytes = Uint8List.fromList(img.encodePng(largeImg));

      final result = AttachmentFileProcessor.processBytes(
        rawBytes: pngBytes,
        fileName: 'hero.png',
      );

      expect(result.isImage, isTrue);
      expect(result.width, 1920);
      expect(result.height, 960);
      expect(result.mimeType, 'image/jpeg');
      expect(result.fileName, 'hero.jpg');
    });

    test('PDF 保留原始字节同时提取纯文本', () {
      final doc = PdfDocument();
      final page = doc.pages.add();
      page.graphics.drawString(
        'Gomao PDF Specification 2026',
        PdfStandardFont(PdfFontFamily.helvetica, 14),
      );
      final pdfBytes = Uint8List.fromList(doc.saveSync());
      doc.dispose();

      final result = AttachmentFileProcessor.processBytes(
        rawBytes: pdfBytes,
        fileName: 'spec.pdf',
      );

      expect(result.isPdf, isTrue);
      expect(result.bytes.length, pdfBytes.length);
      expect(result.extractedText, contains('Gomao PDF Specification 2026'));
    });

    test('源码文件提取 UTF-8 文本并对超长文件自动截断', () {
      final longCode = List.filled(50000, 'a').join();
      final result = AttachmentFileProcessor.processBytes(
        rawBytes: Uint8List.fromList(utf8.encode(longCode)),
        fileName: 'main.dart',
      );

      expect(result.extractedText, isNotNull);
      expect(result.extractedText!, contains('已自动截断'));
    });
  });

  group('附件发送落盘、协议透传与 Markdown 导出', () {
    late AppDatabase db;
    late Directory tempDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.inMemory();
      tempDir = await Directory.systemTemp.createTemp('gomao_phase4_test_');
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('带图片与代码附件发送时落盘并透传给协议，删消息时清理本地文件', () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = AttachmentStorage(
        rootDirectoryProvider: () async => tempDir,
      );
      final adapter = _CaptureAdapter();

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
          attachmentStorageProvider.overrideWithValue(storage),
          secureKeyStorageProvider.overrideWithValue(
            InMemorySecureKeyStorage(),
          ),
          llmProtocolRegistryProvider.overrideWithValue(
            LlmProtocolRegistry(
              adapters: {LlmProtocolType.openaiChat: adapter},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ps = container.read(providerServiceProvider);
      final pid = await ps.saveProvider(
        name: 'Test',
        protocolType: LlmProtocolType.openaiChat,
        baseUrl: 'https://mock.local/v1',
        apiKey: 'sk-test',
      );
      await ps.saveModel(
        providerId: pid,
        modelId: 'gpt-5.2',
        displayName: 'GPT-5.2',
        supportsVision: true,
        isDefault: true,
      );

      final tinyImg = img.Image(width: 64, height: 64);
      final imgAtt = AttachmentFileProcessor.processBytes(
        rawBytes: Uint8List.fromList(img.encodePng(tinyImg)),
        fileName: 'pic.png',
      );
      final codeAtt = AttachmentFileProcessor.processBytes(
        rawBytes: Uint8List.fromList(utf8.encode('print("hi");')),
        fileName: 'demo.dart',
      );

      await container
          .read(chatControllerProvider.notifier)
          .sendMessage(text: '分析这两个附件', attachments: [imgAtt, codeAtt]);

      expect(adapter.captured, isNotNull);
      final sentAttachments = adapter.captured!.messages.last.attachments;
      expect(sentAttachments.length, 2);
      expect(sentAttachments[0].isImage, isTrue);
      expect(sentAttachments[0].bytes, isNotEmpty);
      expect(sentAttachments[1].extractedText, 'print("hi");');

      final activeId = container.read(activeConversationIdProvider)!;
      final msgs = await db.messageDao.getMessagesByConversation(activeId);
      final storedAtts = await db.attachmentDao.getAttachmentsByMessage(
        msgs.first.id,
      );
      expect(storedAtts.length, 2);

      final resolvedImg = await storage.resolveFile(
        storedAtts.first.relativePath,
      );
      expect(await resolvedImg.exists(), isTrue);

      // 删除用户消息后，对应沙盒附件文件同步被清理
      await container
          .read(chatControllerProvider.notifier)
          .deleteMessage(msgs.first.id);
      expect(await resolvedImg.exists(), isFalse);
    });

    test('ConversationExportService 生成含可选思考折叠块的 Markdown', () async {
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
      );
      addTearDown(container.dispose);

      await db.conversationDao.upsertConversation(
        ConversationsCompanion.insert(id: 'c_exp', title: '导出测试'),
      );
      final blocks = [
        const ThinkingBlock(text: '推导过程 X', durationMs: 1500),
        const TextBlock(text: '结论 Y'),
      ];
      await db.messageDao.upsertMessage(
        MessagesCompanion.insert(
          id: 'm_exp',
          conversationId: 'c_exp',
          role: 'assistant',
          modelId: const Value('deepseek-reasoner'),
          blocksJson: Value(encodeMessageBlocks(blocks)),
          plainText: Value(extractPlainTextFromBlocks(blocks)),
        ),
      );

      final conv = (await db.conversationDao.getConversationById('c_exp'))!;
      final exportSvc = container.read(conversationExportServiceProvider);

      final withThinking = await exportSvc.buildMarkdown(
        conv,
        includeThinking: true,
      );
      expect(withThinking, contains('<details>'));
      expect(withThinking, contains('推导过程 X'));
      expect(withThinking, contains('结论 Y'));

      final withoutThinking = await exportSvc.buildMarkdown(
        conv,
        includeThinking: false,
      );
      expect(withoutThinking, isNot(contains('推导过程 X')));
      expect(withoutThinking, contains('结论 Y'));
    });

    test('VoiceTranscriptionService 过滤 Whisper 静音幻觉字幕与死循环重复输出', () {
      expect(
        VoiceTranscriptionService.filterWhisperHallucination(
          '请不吝点赞 订阅 转发 打赏支持明镜与点点栏目',
        ),
        isEmpty,
      );
      expect(
        VoiceTranscriptionService.filterWhisperHallucination(
          'Subtitles by the Amara.org community',
        ),
        isEmpty,
      );
      expect(
        VoiceTranscriptionService.filterWhisperHallucination(
          '谢谢 谢谢 谢谢 谢谢 谢谢 谢谢',
        ),
        isEmpty,
      );
      expect(
        VoiceTranscriptionService.filterWhisperHallucination(
          '帮我分析这个 Flutter 项目',
        ),
        '帮我分析这个 Flutter 项目',
      );
    });
  });
}
