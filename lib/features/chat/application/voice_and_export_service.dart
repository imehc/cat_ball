import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/network/llm_exception.dart';
import '../../../core/utils/platform_utils.dart';
import '../../../core/utils/text_utils.dart';
import '../../../protocols/llm_protocol.dart';
import '../../../protocols/llm_registry.dart';
import '../../providers/application/provider_service.dart';
import '../domain/conversation_branch.dart';
import '../domain/conversation_parameters.dart';
import '../domain/message_block.dart';

/// 解耦的语音录制与语音转文字（STT）服务
///
/// 不再硬编码绑定全局单例 OpenAI 客户端，而是自动选用用户已启用的 OpenAI 兼容服务商
/// （调用 `/audio/transcriptions` 接口，支持自定义转写模型名，默认 `whisper-1`）。
class VoiceTranscriptionService {
  VoiceTranscriptionService(this._ref);

  final Ref _ref;
  final AudioRecorder _recorder = AudioRecorder();

  /// 开始录音（自动检查麦克风权限并将临时音频写入应用缓存目录）
  Future<bool> startRecording() async {
    final hasPerm = await _recorder.hasPermission();
    if (!hasPerm) return false;

    final tempDir = await getTemporaryDirectory();
    final path = p.join(
      tempDir.path,
      'gomao_voice_${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: path,
    );
    return true;
  }

  /// 停止录音并返回音频文件路径；未在录音时返回 `null`
  Future<String?> stopRecording() async {
    if (!await _recorder.isRecording()) return null;
    return _recorder.stop();
  }

  /// 将录音文件发送到兼容 `/audio/transcriptions` 的服务商转为文本
  Future<String> transcribeFile(
    String audioPath, {
    String model = 'whisper-1',
  }) async {
    final db = _ref.read(appDatabaseProvider);
    final providers = await db.providerDao.getEnabledProviders();
    final candidate = providers.where((item) {
      final type = LlmProtocolType.fromStorage(item.protocolType);
      return type == LlmProtocolType.openaiChat ||
          type == LlmProtocolType.openaiResponses;
    }).firstOrNull;

    if (candidate == null) {
      throw const LlmException(
        kind: LlmErrorKind.unsupported,
        message: '语音转文字需要至少配置一个已启用的 OpenAI 兼容服务商',
      );
    }

    final config = await _ref
        .read(providerServiceProvider)
        .buildRuntimeConfig(candidate);
    final dio = _ref.read(llmDioProvider);

    try {
      final formData = FormData.fromMap({
        'model': model,
        'file': await MultipartFile.fromFile(
          audioPath,
          filename: p.basename(audioPath),
        ),
      });
      final headers = <String, String>{...config.customHeaders};
      if (config.apiKey != null && config.apiKey!.isNotEmpty) {
        headers['Authorization'] = 'Bearer ${config.apiKey}';
      }

      final response = await dio.post<dynamic>(
        '${config.normalizedBaseUrl}/audio/transcriptions',
        data: formData,
        options: Options(headers: headers),
      );
      final data = response.data;
      if (data is Map && data['text'] is String) {
        return (data['text'] as String).trim();
      }
      if (data is String) return data.trim();
      return '';
    } on DioException catch (error) {
      throw LlmException.fromDio(error);
    } finally {
      // 转写完成后清理临时录音文件
      try {
        final file = File(audioPath);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  /// 释放底层录音机资源
  Future<void> dispose() => _recorder.dispose();
}

/// 会话导出服务（支持结构化 Markdown，包含可选思考折叠块与附件引用）
class ConversationExportService {
  ConversationExportService(this._ref);

  final Ref _ref;

  /// 将指定会话渲染为结构清晰的 Markdown 文本
  Future<String> buildMarkdown(
    ConversationEntity conversation, {
    bool includeThinking = true,
  }) async {
    final db = _ref.read(appDatabaseProvider);
    final allMessages = await db.messageDao.getMessagesByConversation(
      conversation.id,
    );
    final branchState = ConversationParameters.fromJsonString(
      conversation.parametersJson,
    ).branchState;
    final messages = ConversationBranchTree.resolveActivePath(
      allMessages: allMessages,
      branchState: branchState,
    ).map((n) => n.message).toList();

    final buf = StringBuffer();
    buf.writeln('# ${conversation.title}');
    buf.writeln();

    for (final msg in messages) {
      final blocks = decodeMessageBlocks(msg.blocksJson);
      final roleHeader = msg.role == 'user'
          ? '## User'
          : '## Assistant${msg.modelId != null ? ' (${msg.modelId})' : ''}';
      buf.writeln(roleHeader);
      buf.writeln();

      for (final block in blocks) {
        switch (block) {
          case ThinkingBlock(:final text, :final durationMs):
            if (!includeThinking || text.trim().isEmpty) continue;
            final dur = durationMs != null && durationMs > 0
                ? ' (${TextUtils.formatDurationMs(durationMs)})'
                : '';
            buf.writeln('<details>');
            buf.writeln('<summary>Thinking$dur</summary>');
            buf.writeln();
            buf.writeln(text.trim());
            buf.writeln();
            buf.writeln('</details>');
            buf.writeln();
          case TextBlock(:final text):
            if (text.trim().isNotEmpty) {
              buf.writeln(text.trim());
              buf.writeln();
            }
          case AttachmentBlock(:final fileName, :final sizeBytes):
            buf.writeln(
              '- 📎 `$fileName` (${TextUtils.formatFileSize(sizeBytes)})',
            );
            buf.writeln();
          case CitationBlock(:final title, :final url):
            buf.writeln('- 🔗 [$title]($url)');
          case ErrorBlock(:final message):
            buf.writeln('> ⚠️ Error: $message');
            buf.writeln();
          case ToolCallBlock() || ToolResultBlock():
            break;
        }
      }
      buf.writeln('---');
      buf.writeln();
    }

    return buf.toString();
  }

  /// 导出会话为 Markdown 文件（桌面端弹出另存为对话框，移动端调起系统分享）
  Future<bool> exportMarkdownFile(
    ConversationEntity conversation, {
    bool includeThinking = true,
  }) async {
    final markdown = await buildMarkdown(
      conversation,
      includeThinking: includeThinking,
    );
    final safeFileName = _sanitizeFileName('${conversation.title}.md');

    if (PlatformUtils.isDesktop) {
      final savedUri = await FilePicker.saveFile(
        fileName: safeFileName,
        bytes: Uint8List.fromList(utf8.encode(markdown)),
      );
      return savedUri != null;
    }

    final docDir = await getApplicationDocumentsDirectory();
    final exportDir = Directory(p.join(docDir.path, 'exports'));
    await exportDir.create(recursive: true);
    final file = File(p.join(exportDir.path, safeFileName));
    await file.writeAsString(markdown);
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: conversation.title),
    );
    return true;
  }

  String _sanitizeFileName(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\\/:*?"<>|\r\n]'), '_').trim();
    return cleaned.isEmpty ? 'gomao_chat.md' : cleaned;
  }
}

final voiceTranscriptionServiceProvider = Provider<VoiceTranscriptionService>((
  ref,
) {
  final service = VoiceTranscriptionService(ref);
  ref.onDispose(service.dispose);
  return service;
});

final conversationExportServiceProvider = Provider<ConversationExportService>(
  (ref) => ConversationExportService(ref),
);
