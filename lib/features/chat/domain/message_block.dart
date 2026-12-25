import 'dart:convert';

/// 消息内容块（Block）抽象基类
///
/// 采用 Dart 3 `sealed class` 建模，确保消息可以自由组合文本、思考过程、多模态附件、
/// 工具调用、联网引用与错误提示，未来新增内容形态无需频繁修改 SQLite 表结构，
/// 并在 UI 渲染与协议序列化处通过 `switch` 模式匹配获得编译期穷尽校验。
sealed class MessageBlock {
  const MessageBlock();

  /// 块类型标识（写入 JSON `type` 字段）
  String get type;

  /// 序列化为 JSON Map
  Map<String, dynamic> toJson();

  /// 从 JSON Map 反序列化为对应的具体块类型；遇到未知类型时平滑降级为文本块以保证前向兼容
  factory MessageBlock.fromJson(Map<String, dynamic> json) {
    final type = json['type'] as String? ?? 'text';
    return switch (type) {
      'text' => TextBlock(text: json['text'] as String? ?? ''),
      'thinking' => ThinkingBlock(
        text: json['text'] as String? ?? '',
        durationMs: json['durationMs'] as int?,
        signature: json['signature'] as String?,
      ),
      'attachment' => AttachmentBlock(
        attachmentId: json['attachmentId'] as String? ?? '',
        fileName: json['fileName'] as String? ?? '',
        mimeType: json['mimeType'] as String? ?? 'application/octet-stream',
        sizeBytes: json['sizeBytes'] as int? ?? 0,
      ),
      'skill' => SkillBlock(
        skillId: json['skillId'] as String? ?? '',
        skillName: json['skillName'] as String? ?? '',
      ),
      'tool_call' => ToolCallBlock(
        callId: json['callId'] as String? ?? '',
        toolName: json['toolName'] as String? ?? '',
        argumentsJson: json['argumentsJson'] as String? ?? '{}',
      ),
      'tool_result' => ToolResultBlock(
        callId: json['callId'] as String? ?? '',
        toolName: json['toolName'] as String? ?? '',
        content: json['content'] as String? ?? '',
        isError: json['isError'] as bool? ?? false,
        durationMs: json['durationMs'] as int?,
      ),
      'citation' => CitationBlock(
        title: json['title'] as String? ?? '',
        url: json['url'] as String? ?? '',
        snippet: json['snippet'] as String?,
      ),
      'error' => ErrorBlock(
        message: json['message'] as String? ?? '',
        code: json['code'] as String?,
      ),
      _ => TextBlock(text: json['text'] as String? ?? ''),
    };
  }
}

/// 正文 Markdown 文本块
final class TextBlock extends MessageBlock {
  const TextBlock({required this.text});

  /// Markdown 正文内容
  final String text;

  @override
  String get type => 'text';

  @override
  Map<String, dynamic> toJson() => {'type': type, 'text': text};

  @override
  bool operator ==(Object other) => other is TextBlock && other.text == text;

  @override
  int get hashCode => Object.hash(type, text);
}

/// 深度思考 / 思维链（Reasoning / Thinking）内容块
final class ThinkingBlock extends MessageBlock {
  const ThinkingBlock({required this.text, this.durationMs, this.signature});

  /// 思考过程文本（支持 Markdown）
  final String text;

  /// 思考耗时（毫秒）
  final int? durationMs;

  /// 部分协议（如 Anthropic Extended Thinking）多轮回传所需的思考签名
  final String? signature;

  @override
  String get type => 'thinking';

  @override
  Map<String, dynamic> toJson() => {
    'type': type,
    'text': text,
    if (durationMs != null) 'durationMs': durationMs,
    if (signature != null) 'signature': signature,
  };

  @override
  bool operator ==(Object other) =>
      other is ThinkingBlock &&
      other.text == text &&
      other.durationMs == durationMs &&
      other.signature == signature;

  @override
  int get hashCode => Object.hash(type, text, durationMs, signature);
}

/// 附件引用块（实际二进制文件由 `AttachmentStorage` 与 `attachments` 表管理）
final class AttachmentBlock extends MessageBlock {
  const AttachmentBlock({
    required this.attachmentId,
    required this.fileName,
    required this.mimeType,
    required this.sizeBytes,
  });

  /// 关联 `attachments.id`
  final String attachmentId;

  /// 原始文件名
  final String fileName;

  /// MIME 类型（如 `image/png`、`application/pdf`）
  final String mimeType;

  /// 文件大小（字节）
  final int sizeBytes;

  /// 判断是否为图片附件
  bool get isImage => mimeType.startsWith('image/');

  @override
  String get type => 'attachment';

  @override
  Map<String, dynamic> toJson() => {
    'type': type,
    'attachmentId': attachmentId,
    'fileName': fileName,
    'mimeType': mimeType,
    'sizeBytes': sizeBytes,
  };

  @override
  bool operator ==(Object other) =>
      other is AttachmentBlock &&
      other.attachmentId == attachmentId &&
      other.fileName == fileName &&
      other.mimeType == mimeType &&
      other.sizeBytes == sizeBytes;

  @override
  int get hashCode =>
      Object.hash(type, attachmentId, fileName, mimeType, sizeBytes);
}

/// 用户主动调用的技能（Skill）标记块（持久化于用户消息内，用于气泡展示与单轮精准注入）
final class SkillBlock extends MessageBlock {
  const SkillBlock({required this.skillId, required this.skillName});

  /// 技能唯一 ID（关联 `SkillConfig.id`）
  final String skillId;

  /// 技能展示名称
  final String skillName;

  @override
  String get type => 'skill';

  @override
  Map<String, dynamic> toJson() => {
    'type': type,
    'skillId': skillId,
    'skillName': skillName,
  };

  @override
  bool operator ==(Object other) =>
      other is SkillBlock &&
      other.skillId == skillId &&
      other.skillName == skillName;

  @override
  int get hashCode => Object.hash(type, skillId, skillName);
}

/// 模型发起的工具调用（Function Calling / MCP Tool Call）块
final class ToolCallBlock extends MessageBlock {
  const ToolCallBlock({
    required this.callId,
    required this.toolName,
    required this.argumentsJson,
  });

  /// 工具调用唯一标识（与结果块对应）
  final String callId;

  /// 工具名称
  final String toolName;

  /// JSON 格式的参数字符串
  final String argumentsJson;

  @override
  String get type => 'tool_call';

  @override
  Map<String, dynamic> toJson() => {
    'type': type,
    'callId': callId,
    'toolName': toolName,
    'argumentsJson': argumentsJson,
  };

  @override
  bool operator ==(Object other) =>
      other is ToolCallBlock &&
      other.callId == callId &&
      other.toolName == toolName &&
      other.argumentsJson == argumentsJson;

  @override
  int get hashCode => Object.hash(type, callId, toolName, argumentsJson);
}

/// 工具调用返回结果块
final class ToolResultBlock extends MessageBlock {
  const ToolResultBlock({
    required this.callId,
    required this.toolName,
    required this.content,
    this.isError = false,
    this.durationMs,
  });

  /// 关联的调用 ID
  final String callId;

  /// 工具名称
  final String toolName;

  /// 返回文本内容
  final String content;

  /// 工具执行是否失败
  final bool isError;

  /// 工具执行耗时（毫秒）
  final int? durationMs;

  @override
  String get type => 'tool_result';

  @override
  Map<String, dynamic> toJson() => {
    'type': type,
    'callId': callId,
    'toolName': toolName,
    'content': content,
    'isError': isError,
    if (durationMs != null) 'durationMs': durationMs,
  };

  @override
  bool operator ==(Object other) =>
      other is ToolResultBlock &&
      other.callId == callId &&
      other.toolName == toolName &&
      other.content == content &&
      other.isError == isError &&
      other.durationMs == durationMs;

  @override
  int get hashCode =>
      Object.hash(type, callId, toolName, content, isError, durationMs);
}

/// 联网搜索 / 知识库参考引用来源块
final class CitationBlock extends MessageBlock {
  const CitationBlock({required this.title, required this.url, this.snippet});

  /// 来源标题
  final String title;

  /// 来源链接
  final String url;

  /// 摘录片段
  final String? snippet;

  @override
  String get type => 'citation';

  @override
  Map<String, dynamic> toJson() => {
    'type': type,
    'title': title,
    'url': url,
    if (snippet != null) 'snippet': snippet,
  };

  @override
  bool operator ==(Object other) =>
      other is CitationBlock &&
      other.title == title &&
      other.url == url &&
      other.snippet == snippet;

  @override
  int get hashCode => Object.hash(type, title, url, snippet);
}

/// 错误提示块（请求异常、鉴权失败或网络断开时展示在消息流中）
final class ErrorBlock extends MessageBlock {
  const ErrorBlock({required this.message, this.code});

  /// 面向用户的可读错误描述
  final String message;

  /// 可选错误码（如 HTTP 状态码或协议错误类型）
  final String? code;

  @override
  String get type => 'error';

  @override
  Map<String, dynamic> toJson() => {
    'type': type,
    'message': message,
    if (code != null) 'code': code,
  };

  @override
  bool operator ==(Object other) =>
      other is ErrorBlock && other.message == message && other.code == code;

  @override
  int get hashCode => Object.hash(type, message, code);
}

/// 将 [MessageBlock] 列表编码为 JSON 字符串存入数据库
String encodeMessageBlocks(List<MessageBlock> blocks) {
  return jsonEncode(blocks.map((b) => b.toJson()).toList());
}

/// 从数据库 JSON 字符串解码为 [MessageBlock] 列表
List<MessageBlock> decodeMessageBlocks(String rawJson) {
  if (rawJson.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(MessageBlock.fromJson)
        .toList();
  } catch (_) {
    // 异常 JSON 兜底为纯文本块，避免单条脏数据影响整段会话展示
    return [TextBlock(text: rawJson)];
  }
}

/// 提取消息块列表中的可检索纯文本（用于写入 `messages.plainText` 供 FTS5 全文检索）
String extractPlainTextFromBlocks(List<MessageBlock> blocks) {
  final parts = <String>[];
  for (final block in blocks) {
    switch (block) {
      case TextBlock(:final text) when text.trim().isNotEmpty:
        parts.add(text.trim());
      case ThinkingBlock(:final text) when text.trim().isNotEmpty:
        parts.add(text.trim());
      case AttachmentBlock(:final fileName) when fileName.trim().isNotEmpty:
        parts.add(fileName.trim());
      case SkillBlock(:final skillName) when skillName.trim().isNotEmpty:
        parts.add('/${skillName.trim()}');
      case ErrorBlock(:final message) when message.trim().isNotEmpty:
        parts.add(message.trim());
      case CitationBlock(:final title) when title.trim().isNotEmpty:
        parts.add(title.trim());
      case ToolCallBlock() || ToolResultBlock():
        // 工具调用原始 JSON 不纳入普通对话关键词检索，避免噪音
        break;
      default:
        break;
    }
  }
  return parts.join('\n');
}
