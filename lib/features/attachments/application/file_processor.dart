import 'dart:convert';
import 'dart:typed_data';

import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:image/image.dart' as img;
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// 待发送的多模态附件草稿模型
///
/// 附件在用户点击发送前暂存于内存；发送时由 `ChatController` 统一落盘到
/// `AttachmentStorage` 沙盒并写入 Drift `attachments` 表。
class DraftAttachment {
  const DraftAttachment({
    required this.id,
    required this.fileName,
    required this.mimeType,
    required this.bytes,
    required this.sizeBytes,
    this.extractedText,
    this.width,
    this.height,
  });

  final String id;
  final String fileName;
  final String mimeType;
  final Uint8List bytes;
  final int sizeBytes;

  /// 文档/代码/PDF 提取后的纯文本缓存（供不支持原生文件的协议降级使用）
  final String? extractedText;

  /// 图片像素宽度（非图片为 `null`）
  final int? width;

  /// 图片像素高度（非图片为 `null`）
  final int? height;

  bool get isImage => mimeType.startsWith('image/');
  bool get isPdf => mimeType == 'application/pdf';
}

/// 多模态附件处理管线（图片压缩缩放 + PDF 纯文本提取 + 代码/文档安全解码）
class AttachmentFileProcessor {
  AttachmentFileProcessor._();

  /// 单个附件允许的最大原始体积（20 MB）
  static const int maxRawFileBytes = 20 * 1024 * 1024;

  /// 图片长边缩放上限（1920px 兼顾多模态识别清晰度与 Token 成本）
  static const int maxImageDimension = 1920;

  /// 触发图片重压缩的体积阈值（1.2 MB）
  static const int imageCompressThresholdBytes = 1200 * 1024;

  /// 单个文档提取文本的最大字符数上限，避免超大文档撑爆上下文窗口
  static const int maxExtractedChars = 48000;

  /// 常见纯文本与编程语言扩展名集合
  static const Set<String> _textExtensions = {
    '.txt',
    '.md',
    '.markdown',
    '.json',
    '.jsonl',
    '.yaml',
    '.yml',
    '.xml',
    '.csv',
    '.tsv',
    '.log',
    '.ini',
    '.toml',
    '.cfg',
    '.conf',
    '.env',
    '.dart',
    '.ts',
    '.tsx',
    '.js',
    '.jsx',
    '.mjs',
    '.cjs',
    '.py',
    '.rb',
    '.go',
    '.rs',
    '.java',
    '.kt',
    '.kts',
    '.swift',
    '.m',
    '.mm',
    '.c',
    '.h',
    '.cpp',
    '.cc',
    '.hpp',
    '.cs',
    '.php',
    '.sh',
    '.bash',
    '.zsh',
    '.ps1',
    '.sql',
    '.html',
    '.htm',
    '.css',
    '.scss',
    '.less',
    '.vue',
    '.svelte',
    '.dockerfile',
    '.gradle',
    '.cmake',
    '.makefile',
  };

  /// 处理原始文件字节并产出规范化的 [DraftAttachment]
  static DraftAttachment processBytes({
    required Uint8List rawBytes,
    required String fileName,
    String? explicitMimeType,
  }) {
    final safeName = fileName.trim().isEmpty
        ? 'attachment.bin'
        : fileName.trim();
    final detectedMime =
        explicitMimeType ??
        lookupMimeType(safeName, headerBytes: rawBytes.take(32).toList()) ??
        _fallbackMimeByExtension(safeName);

    // 1. 图片分支：解析宽高并在超尺寸/超体积时自动压缩为高清 JPEG
    if (detectedMime.startsWith('image/')) {
      return _processImage(
        rawBytes: rawBytes,
        fileName: safeName,
        mimeType: detectedMime,
      );
    }

    // 2. PDF 分支：保留原始字节（供原生 PDF 协议直传），并同步提取纯文本供兼容协议降级
    if (detectedMime == 'application/pdf' ||
        p.extension(safeName).toLowerCase() == '.pdf') {
      final extracted = extractPdfText(rawBytes);
      return DraftAttachment(
        id: _uuid.v4(),
        fileName: safeName,
        mimeType: 'application/pdf',
        bytes: rawBytes,
        sizeBytes: rawBytes.length,
        extractedText: extracted,
      );
    }

    // 3. 文档与源代码分支：安全解码 UTF-8 并附带超长截断提示
    if (isTextFile(safeName, detectedMime)) {
      final decoded = _decodeAndTruncateText(rawBytes);
      return DraftAttachment(
        id: _uuid.v4(),
        fileName: safeName,
        mimeType: detectedMime,
        bytes: rawBytes,
        sizeBytes: rawBytes.length,
        extractedText: decoded,
      );
    }

    // 4. 其他未知二进制文件：原样保存元数据
    return DraftAttachment(
      id: _uuid.v4(),
      fileName: safeName,
      mimeType: detectedMime,
      bytes: rawBytes,
      sizeBytes: rawBytes.length,
    );
  }

  /// 判断文件是否属于可提取纯文本的文档/源码类型
  static bool isTextFile(String fileName, String mimeType) {
    if (mimeType.startsWith('text/')) return true;
    if (mimeType == 'application/json' ||
        mimeType == 'application/xml' ||
        mimeType == 'application/javascript' ||
        mimeType == 'application/x-yaml') {
      return true;
    }
    final ext = p.extension(fileName).toLowerCase();
    if (_textExtensions.contains(ext)) return true;
    final baseLower = p.basename(fileName).toLowerCase();
    return baseLower == 'dockerfile' ||
        baseLower == 'makefile' ||
        baseLower == 'readme' ||
        baseLower == 'license';
  }

  /// 使用 Syncfusion 纯 Dart PDF 引擎提取 PDF 全文并做长度截断保护
  static String? extractPdfText(Uint8List pdfBytes) {
    PdfDocument? document;
    try {
      document = PdfDocument(inputBytes: pdfBytes);
      final rawText = PdfTextExtractor(document).extractText().trim();
      if (rawText.isEmpty) return null;
      return _truncateExtracted(rawText);
    } catch (err, stackTrace) {
      AppLogger.warning('PDF 文本提取失败，将仅尝试原生 PDF 协议直传', err, stackTrace);
      return null;
    } finally {
      document?.dispose();
    }
  }

  static DraftAttachment _processImage({
    required Uint8List rawBytes,
    required String fileName,
    required String mimeType,
  }) {
    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        return DraftAttachment(
          id: _uuid.v4(),
          fileName: fileName,
          mimeType: mimeType,
          bytes: rawBytes,
          sizeBytes: rawBytes.length,
        );
      }

      var processed = decoded;
      var needsEncode = false;

      if (decoded.width > maxImageDimension ||
          decoded.height > maxImageDimension) {
        processed = decoded.width >= decoded.height
            ? img.copyResize(decoded, width: maxImageDimension)
            : img.copyResize(decoded, height: maxImageDimension);
        needsEncode = true;
      } else if (rawBytes.length > imageCompressThresholdBytes) {
        needsEncode = true;
      }

      if (needsEncode) {
        final jpegBytes = Uint8List.fromList(
          img.encodeJpg(processed, quality: 85),
        );
        // 仅当压缩结果确实更小或发生尺寸缩放时采用压缩版本
        if (jpegBytes.length < rawBytes.length || processed != decoded) {
          final jpgName = '${p.basenameWithoutExtension(fileName)}.jpg';
          return DraftAttachment(
            id: _uuid.v4(),
            fileName: jpgName,
            mimeType: 'image/jpeg',
            bytes: jpegBytes,
            sizeBytes: jpegBytes.length,
            width: processed.width,
            height: processed.height,
          );
        }
      }

      return DraftAttachment(
        id: _uuid.v4(),
        fileName: fileName,
        mimeType: mimeType,
        bytes: rawBytes,
        sizeBytes: rawBytes.length,
        width: decoded.width,
        height: decoded.height,
      );
    } catch (err) {
      AppLogger.debug('图片元信息解码跳过，保留原图字节: $err');
      return DraftAttachment(
        id: _uuid.v4(),
        fileName: fileName,
        mimeType: mimeType,
        bytes: rawBytes,
        sizeBytes: rawBytes.length,
      );
    }
  }

  static String _decodeAndTruncateText(Uint8List bytes) {
    final text = utf8.decode(bytes, allowMalformed: true);
    return _truncateExtracted(text);
  }

  static String _truncateExtracted(String text) {
    if (text.length <= maxExtractedChars) return text;
    return '${text.substring(0, maxExtractedChars)}\n\n'
        '[注：文档内容较长，已自动截断至前 $maxExtractedChars 字符]';
  }

  static String _fallbackMimeByExtension(String fileName) {
    final ext = p.extension(fileName).toLowerCase();
    if (_textExtensions.contains(ext)) return 'text/plain';
    return 'application/octet-stream';
  }
}
