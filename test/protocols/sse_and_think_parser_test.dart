import 'dart:convert';
import 'dart:typed_data';

import 'package:cat_ball/core/network/sse_transformer.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/protocols/parsers/think_tag_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SseTransformer 与 NdjsonTransformer', () {
    test('安全处理跨 Chunk 截断的中文 UTF-8、心跳注释行、多行 data 与 EOF 冲刷', () async {
      const payload =
          ': OPENROUTER PROCESSING\r\n'
          'event: content_block_delta\r\n'
          'data: {"text":"戈矛"}\r\n\r\n'
          'data: line1\n'
          'data: line2\n\n'
          'data: final_without_trailing_blank';
      final bytes = utf8.encode(payload);

      // 故意按 3 字节极小分片切割，强制切断多字节中文 UTF-8 序列与 \r\n 换行符
      final chunks = <Uint8List>[];
      for (var i = 0; i < bytes.length; i += 3) {
        final end = i + 3 > bytes.length ? bytes.length : i + 3;
        chunks.add(Uint8List.fromList(bytes.sublist(i, end)));
      }

      final events = await Stream.fromIterable(
        chunks,
      ).transform(const SseTransformer()).toList();

      expect(events.length, 3);
      expect(events[0].event, 'content_block_delta');
      expect(events[0].data, '{"text":"戈矛"}');
      expect(events[1].data, 'line1\nline2');
      expect(events[2].data, 'final_without_trailing_blank');
    });

    test('NdjsonTransformer 解析多行流式 JSON 并忽略空行', () async {
      const raw = '{"a":1}\n\n{"b":"你好"}\r\n';
      final bytes = utf8.encode(raw);
      final chunks = [
        Uint8List.fromList(bytes.sublist(0, 12)),
        Uint8List.fromList(bytes.sublist(12)),
      ];

      final objects = await Stream.fromIterable(
        chunks,
      ).transform(const NdjsonTransformer()).toList();

      expect(objects, [
        {'a': 1},
        {'b': '你好'},
      ]);
    });
  });

  group('ThinkTagParser 思维链标签流式状态机', () {
    test('处理跨 Chunk 拆分的 <think> 与 </think> 标签且不丢字', () {
      final parser = ThinkTagParser();
      final inputs = ['前言', '<th', 'ink>先分析', '步骤一</th', 'ink>\n\n最终答案'];

      final events = <LlmStreamEvent>[];
      for (final chunk in inputs) {
        events.addAll(parser.addChunk(chunk));
      }
      events.addAll(parser.flush());

      final thinking = events
          .whereType<ThinkingDeltaEvent>()
          .map((e) => e.delta)
          .join();
      final content = events
          .whereType<ContentDeltaEvent>()
          .map((e) => e.delta)
          .join();

      expect(thinking, '先分析步骤一');
      expect(content, '前言最终答案');
    });

    test('支持 <thought> 标签并在未闭合时由 flush 安全输出', () {
      final parser = ThinkTagParser();
      final events = [
        ...parser.addChunk('<thought>未完待续的思考'),
        ...parser.flush(),
      ];

      final thinking = events
          .whereType<ThinkingDeltaEvent>()
          .map((e) => e.delta)
          .join();
      expect(thinking, '未完待续的思考');
    });

    test('正文中的普通小于号（如 x < y）不会被误吞', () {
      final parser = ThinkTagParser();
      final events = [
        ...parser.addChunk('判断 a < b 且 c <t'),
        ...parser.addChunk('est'),
        ...parser.flush(),
      ];
      final content = events
          .whereType<ContentDeltaEvent>()
          .map((e) => e.delta)
          .join();
      expect(content, '判断 a < b 且 c <test');
    });
  });
}
