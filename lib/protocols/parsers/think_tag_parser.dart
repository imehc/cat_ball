import 'package:cat_ball/protocols/llm_protocol.dart';

/// 流式 `<think>...</think>` / `<thought>...</thought>` 思维链标签拆分状态机
///
/// 许多开源推理模型（如 DeepSeek-R1 蒸馏版、QwQ、本地 Ollama 推理模型）通过兼容接口
/// 在普通 `content` 字段里直接输出 `<think>思考内容</think>最终答案`，且标签本身可能被
/// 拆散在多个相邻的 SSE Chunk 中（例如 `<th` + `ink>`）。
///
/// 本状态机通过最小必要前缀缓冲，实时输出 [ThinkingDeltaEvent] 与 [ContentDeltaEvent]，
/// 并在流结束调用 [flush] 时安全冲刷残留字符，绝不丢字。
class ThinkTagParser {
  ThinkTagParser();

  static const List<({String open, String close})> _tagPairs = [
    (open: '<think>', close: '</think>'),
    (open: '<thought>', close: '</thought>'),
  ];

  bool _inThinking = false;
  String? _activeCloseTag;
  String _buffer = '';

  /// 当前是否正处于思考标签内部
  bool get isInThinking => _inThinking;

  /// 输入一段新增文本块，返回解析出的流式事件列表
  List<LlmStreamEvent> addChunk(String chunk) {
    if (chunk.isEmpty) return const [];
    _buffer += chunk;
    final events = <LlmStreamEvent>[];

    while (_buffer.isNotEmpty) {
      if (!_inThinking) {
        // 1. 尝试寻找最早出现的开始标签
        var bestIndex = -1;
        ({String open, String close})? matchedPair;
        for (final pair in _tagPairs) {
          final idx = _buffer.indexOf(pair.open);
          if (idx != -1 && (bestIndex == -1 || idx < bestIndex)) {
            bestIndex = idx;
            matchedPair = pair;
          }
        }

        if (matchedPair != null) {
          if (bestIndex > 0) {
            events.add(ContentDeltaEvent(_buffer.substring(0, bestIndex)));
          }
          _buffer = _buffer.substring(bestIndex + matchedPair.open.length);
          _inThinking = true;
          _activeCloseTag = matchedPair.close;
          continue;
        }

        // 2. 尚未出现完整开始标签：检查尾部是否可能是某开始标签的截断前缀
        final keepLen = _longestTrailingPrefixLength(
          _buffer,
          _tagPairs.map((p) => p.open),
        );
        final emitLen = _buffer.length - keepLen;
        if (emitLen > 0) {
          events.add(ContentDeltaEvent(_buffer.substring(0, emitLen)));
          _buffer = _buffer.substring(emitLen);
        }
        break;
      } else {
        final closeTag = _activeCloseTag!;
        final closeIndex = _buffer.indexOf(closeTag);
        if (closeIndex != -1) {
          if (closeIndex > 0) {
            events.add(ThinkingDeltaEvent(_buffer.substring(0, closeIndex)));
          }
          _buffer = _buffer.substring(closeIndex + closeTag.length);
          // 剥离闭合标签后紧跟的纯换行，让正文排版更干净
          _buffer = _buffer.replaceFirst(RegExp(r'^\r?\n+'), '');
          _inThinking = false;
          _activeCloseTag = null;
          continue;
        }

        // 检查尾部是否可能是闭合标签的截断前缀（例如 `</thi`）
        final keepLen = _longestTrailingPrefixLength(_buffer, [closeTag]);
        final emitLen = _buffer.length - keepLen;
        if (emitLen > 0) {
          events.add(ThinkingDeltaEvent(_buffer.substring(0, emitLen)));
          _buffer = _buffer.substring(emitLen);
        }
        break;
      }
    }

    return events;
  }

  /// 流结束时冲刷缓冲区中的剩余字符，避免未闭合标签或尾缀被吞掉
  List<LlmStreamEvent> flush() {
    if (_buffer.isEmpty) return const [];
    final remaining = _buffer;
    _buffer = '';
    if (_inThinking) {
      return [ThinkingDeltaEvent(remaining)];
    }
    return [ContentDeltaEvent(remaining)];
  }

  /// 计算 [text] 末尾与任意候选标签前缀重叠的最大长度
  int _longestTrailingPrefixLength(String text, Iterable<String> candidates) {
    var maxKeep = 0;
    for (final tag in candidates) {
      final maxCheck = text.length < tag.length - 1
          ? text.length
          : tag.length - 1;
      for (var len = maxCheck; len > maxKeep; len--) {
        if (text.endsWith(tag.substring(0, len))) {
          maxKeep = len;
          break;
        }
      }
    }
    return maxKeep;
  }
}
