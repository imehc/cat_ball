import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';

import 'services/chatgpt_service.dart';

final chatgpt = ChatGPTService();

final logger = Logger(level: kDebugMode ? Level.trace : Level.info);
