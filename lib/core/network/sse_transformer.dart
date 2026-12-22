import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

/// 单条 Server-Sent Events（SSE）解析事件
class SseEvent {
  const SseEvent({this.event, required this.data, this.id});

  /// 事件类型（对应 `event:` 行，缺省为 `null`）
  final String? event;

  /// 事件载荷（由同一事件内所有 `data:` 行按 `\n` 拼接而成）
  final String data;

  /// 可选事件 ID（对应 `id:` 行）
  final String? id;

  @override
  bool operator ==(Object other) =>
      other is SseEvent &&
      other.event == event &&
      other.data == data &&
      other.id == id;

  @override
  int get hashCode => Object.hash(event, data, id);

  @override
  String toString() => 'SseEvent(event: $event, data: $data, id: $id)';
}

/// 通用断包安全 SSE（`text/event-stream`）流转换器
///
/// 完整处理网络流式传输中的边界情况：
/// 1. 使用 `utf8.decoder` 与 `LineSplitter` 级联，安全处理跨 TCP Chunk 截断的多字节中文 UTF-8；
/// 2. 兼容 `\r\n`、`\n`、`\r` 换行符；
/// 3. 按 SSE 规范忽略以 `:` 开头的心跳/注释行，支持同一事件多行 `data:` 拼接；
/// 4. 在连接正常结束（EOF）时自动冲刷未以空行结尾的最后一条事件。
class SseTransformer extends StreamTransformerBase<Uint8List, SseEvent> {
  const SseTransformer();

  @override
  Stream<SseEvent> bind(Stream<Uint8List> stream) {
    return Stream<SseEvent>.multi((controller) {
      String? currentEvent;
      String? currentId;
      final dataLines = <String>[];

      void dispatchIfNeeded() {
        if (dataLines.isEmpty) {
          currentEvent = null;
          currentId = null;
          return;
        }
        controller.add(
          SseEvent(
            event: currentEvent,
            id: currentId,
            data: dataLines.join('\n'),
          ),
        );
        currentEvent = null;
        currentId = null;
        dataLines.clear();
      }

      final lineStream = stream
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter());

      final subscription = lineStream.listen(
        (line) {
          // 空行表示一条完整 SSE 事件结束
          if (line.isEmpty) {
            dispatchIfNeeded();
            return;
          }
          // 冒号开头为注释或保活心跳（如 OpenRouter 的 `: OPENROUTER PROCESSING`）
          if (line.startsWith(':')) {
            return;
          }

          final colonIndex = line.indexOf(':');
          final String field;
          final String value;
          if (colonIndex == -1) {
            field = line;
            value = '';
          } else {
            field = line.substring(0, colonIndex);
            var rawValue = line.substring(colonIndex + 1);
            // 按 WHATWG SSE 规范：冒号后紧跟的单个前导空格需剥离
            if (rawValue.startsWith(' ')) {
              rawValue = rawValue.substring(1);
            }
            value = rawValue;
          }

          switch (field) {
            case 'event':
              currentEvent = value;
            case 'data':
              dataLines.add(value);
            case 'id':
              currentId = value;
            default:
              // 忽略 retry 等无需上层处理的控制字段
              break;
          }
        },
        onError: controller.addError,
        onDone: () {
          dispatchIfNeeded();
          controller.close();
        },
      );

      controller.onCancel = subscription.cancel;
    });
  }
}

/// 换行分隔 JSON（NDJSON / JSON Lines）流转换器
///
/// 专供 Ollama `/api/chat` 等按行返回 JSON 对象的流式接口使用，同样支持多字节 UTF-8 断包重组。
class NdjsonTransformer
    extends StreamTransformerBase<Uint8List, Map<String, dynamic>> {
  const NdjsonTransformer();

  @override
  Stream<Map<String, dynamic>> bind(Stream<Uint8List> stream) {
    return stream
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .where((line) => line.trim().isNotEmpty)
        .map((line) {
          final decoded = jsonDecode(line);
          if (decoded is Map<String, dynamic>) return decoded;
          throw const FormatException('NDJSON 单行数据不是有效的 JSON 对象');
        });
  }
}
