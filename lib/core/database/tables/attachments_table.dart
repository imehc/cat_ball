import 'package:cat_ball/core/database/tables/messages_table.dart';
import 'package:drift/drift.dart';

/// 附件索引表（`attachments`）
///
/// 存储图片、PDF、代码文件等附件的元数据与沙盒相对路径，不直接存储二进制大对象。
@DataClassName('AttachmentEntity')
class Attachments extends Table {
  /// 附件唯一标识（UUID v4）
  TextColumn get id => text()();

  /// 所属消息 ID（删除消息或级联删除会话时自动移除附件记录）
  TextColumn get messageId =>
      text().references(Messages, #id, onDelete: KeyAction.cascade)();

  /// 原始文件名（如 `architecture.pdf`、`screenshot.png`）
  TextColumn get fileName => text()();

  /// MIME 类型（如 `image/png`、`application/pdf`、`text/markdown`）
  TextColumn get mimeType => text()();

  /// 文件体积（字节）
  IntColumn get sizeBytes => integer()();

  /// 相对于应用文档目录的 POSIX 相对路径（如 `attachments/2026-12/xxx.png`）
  TextColumn get relativePath => text()();

  /// 文档/代码类附件提取后的文本缓存（用于不支持原生文件直传的协议降级发送）
  TextColumn get extractedText => text().nullable()();

  /// 图片宽度（像素，非图片附件为空）
  IntColumn get width => integer().nullable()();

  /// 图片高度（像素，非图片附件为空）
  IntColumn get height => integer().nullable()();

  /// 创建时间
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
