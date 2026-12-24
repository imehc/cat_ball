import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/core/utils/text_utils.dart';
import 'package:cat_ball/features/chat/domain/conversation_branch.dart';
import 'package:cat_ball/features/chat/domain/conversation_parameters.dart';
import 'package:cat_ball/features/chat/domain/message_block.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/protocols/llm_registry.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';

/// 解耦的语音录制与语音转文字（STT）服务
///
/// 不再硬编码绑定全局单例 OpenAI 客户端，而是自动选用用户已启用的 OpenAI 兼容服务商
/// （调用 `/audio/transcriptions` 接口，支持自定义转写模型名，默认 `whisper-1`）。
class VoiceTranscriptionService {
  VoiceTranscriptionService(this._ref);

  final Ref _ref;
  final AudioRecorder _recorder = AudioRecorder();

  StreamSubscription<Amplitude>? _amplitudeSub;
  DateTime? _recordingStartedAt;
  int _validMeterCount = 0;
  int _voicedFrameCount = 0;
  double _peakDb = -160.0;

  /// 常见 Whisper 静音幻觉输出黑名单片段（静音或底噪误识别时过滤）
  static final List<RegExp> _hallucinationPatterns = [
    RegExp(r'字幕由.*提供', caseSensitive: false),
    RegExp(r'请不吝点赞.*订阅.*转发', caseSensitive: false),
    RegExp(r'明镜与点点', caseSensitive: false),
    RegExp(r'感谢收看|谢谢观看|谢谢大家观看', caseSensitive: false),
    RegExp(r'subtitles\s+by\s+the\s+amara\.org', caseSensitive: false),
    RegExp(r'^thanks?\s+for\s+watching[.!\s]*$', caseSensitive: false),
    RegExp(r'^you[.!\s]*$', caseSensitive: false),
  ];

  /// 过滤静音触发的 Whisper 幻觉文本与高频重复循环句
  static String filterWhisperHallucination(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    for (final pattern in _hallucinationPatterns) {
      if (pattern.hasMatch(trimmed)) {
        return '';
      }
    }
    // 识别同一短语连续重复 5 次以上的典型 Whisper 死循环输出
    final segments = trimmed
        .split(RegExp(r'[\n，,。\.！!？?\s]+'))
        .where((s) => s.trim().isNotEmpty)
        .toList();
    if (segments.length >= 6) {
      final freq = <String, int>{};
      for (final seg in segments) {
        freq[seg] = (freq[seg] ?? 0) + 1;
      }
      final maxCount = freq.values.fold<int>(0, (a, b) => a > b ? a : b);
      if (maxCount >= 5 && maxCount / segments.length >= 0.65) {
        return '';
      }
    }
    return trimmed;
  }

  void _startAmplitudeMonitor() {
    _amplitudeSub?.cancel();
    _recordingStartedAt = DateTime.now();
    _validMeterCount = 0;
    _voicedFrameCount = 0;
    _peakDb = -160.0;

    _amplitudeSub = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 100))
        .listen(
          (amp) {
            // 不支持音量采样的平台会恒返回 0.0；真实麦克风采样值为负 dBFS
            if (amp.current < 0) {
              _validMeterCount++;
              if (amp.current > _peakDb) {
                _peakDb = amp.current;
              }
              if (amp.current > -40.0) {
                _voicedFrameCount++;
              }
            }
          },
          onError: (_) {},
        );
  }

  /// 开始录音（自动检查麦克风权限，使用 16kHz 单声道低码率 AAC 加快上传与识别；macOS 异常时回退至 16kHz WAV）
  Future<bool> startRecording() async {
    final hasPerm = await _recorder.hasPermission();
    if (!hasPerm) return false;

    final tempDir = await getTemporaryDirectory();
    if (!await tempDir.exists()) {
      await tempDir.create(recursive: true);
    }
    final ts = DateTime.now().millisecondsSinceEpoch;
    final m4aPath = p.join(tempDir.path, 'gomao_voice_$ts.m4a');
    try {
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          sampleRate: 16000,
          bitRate: 32000,
          numChannels: 1,
        ),
        path: m4aPath,
      );
      _startAmplitudeMonitor();
      return true;
    } catch (_) {
      final wavPath = p.join(tempDir.path, 'gomao_voice_$ts.wav');
      try {
        await _recorder.start(
          const RecordConfig(
            encoder: AudioEncoder.wav,
            sampleRate: 16000,
            numChannels: 1,
          ),
          path: wavPath,
        );
        _startAmplitudeMonitor();
        return true;
      } catch (err) {
        throw LlmException(
          kind: LlmErrorKind.unsupported,
          message: '无法启动麦克风录音：$err',
        );
      }
    }
  }

  /// 停止录音并返回音频文件路径；若录音过短或全程静音未说话，则直接删除临时文件并返回 `null`（0ms 跳过无意义的云端识别）
  Future<String?> stopRecording() async {
    await _amplitudeSub?.cancel();
    _amplitudeSub = null;

    if (!await _recorder.isRecording()) return null;
    final path = await _recorder.stop();
    final elapsedMs = _recordingStartedAt != null
        ? DateTime.now().difference(_recordingStartedAt!).inMilliseconds
        : 0;
    _recordingStartedAt = null;

    if (path == null || path.isEmpty) return null;

    final file = File(path);
    final exists = await file.exists();
    final sizeBytes = exists ? await file.length() : 0;

    final tooShort = elapsedMs < 350 || sizeBytes < 1024;
    final detectedSilence =
        _validMeterCount >= 3 && (_voicedFrameCount < 2 || _peakDb < -40.0);

    if (tooShort || detectedSilence) {
      try {
        if (exists) await file.delete();
      } catch (_) {}
      return null;
    }
    return path;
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
        'temperature': '0',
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
        options: Options(
          headers: headers,
          sendTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 30),
        ),
      );
      final data = response.data;
      if (data is Map && data['text'] is String) {
        return filterWhisperHallucination(data['text'] as String);
      }
      if (data is String) return filterWhisperHallucination(data);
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
  Future<void> dispose() async {
    await _amplitudeSub?.cancel();
    _amplitudeSub = null;
    await _recorder.dispose();
  }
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
          case SkillBlock(:final skillName):
            buf.writeln('- ✨ `/$skillName`');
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

  /// 导出会话为 Markdown 文件（桌面端弹出另存为对话框，移动端调起系统分享；用户取消/关闭分享面板时返回 `false`）
  Future<bool> exportMarkdownFile(
    ConversationEntity conversation, {
    bool includeThinking = true,
    Rect? sharePositionOrigin,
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
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: conversation.title,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
    return result.status == ShareResultStatus.success;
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
