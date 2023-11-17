import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';
import 'package:uuid/uuid.dart';

import 'data/database.dart';
import 'services/chatgpt_service.dart';
import 'services/export_service.dart';
import 'services/local_store.dart';
import 'services/record.dart';

final chatgpt = ChatGPTService();

final logger = Logger(level: kDebugMode ? Level.trace : Level.info);

const uuid = Uuid();

late AppDatabase db;

setupDatabse() async {
  db = await initDatabase();
}

final recorder = RecordService();

final localStorage = LocalStoreService();

final exportService = ExportService();
