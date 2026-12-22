import 'dart:async';

import 'package:floor/floor.dart';
import 'package:sqflite/sqflite.dart' as sqflite;

import '../injection.dart';
import '../models/message.dart';
import '../models/session.dart';
import 'converter/datetime_converter.dart';
import 'dao/message_dao.dart';
import 'dao/session_dao.dart';

part 'database.g.dart';

@Database(version: 4, entities: [Message, Session])
// ignore: experimental_member_use
@TypeConverters([DateTimeConverter])
abstract class AppDatabase extends FloorDatabase {
  MessageDao get messageDao;
  SessionDao get sessionDao;
}

Future<AppDatabase> initDatabase() async {
  logger.i(
    'database path: ${await sqfliteDatabaseFactory.getDatabasePath("app_database.db")}',
  );
  return await $FloorAppDatabase
      .databaseBuilder('app_database.db')
      .addMigrations([
        Migration(1, 2, (database) async {
          await database.execute(
            'CREATE TABLE IF NOT EXISTS `Session` (`id` INTEGER PRIMARY KEY AUTOINCREMENT, `title` TEXT NOT NULL)',
          );
          await database.execute(
            'ALTER TABLE Message ADD COLUMN session_id INTEGER',
          );
          await database.execute(
            'insert into Session (id, title) values (1, "Default")',
          );
          await database.execute('UPDATE Message SET session_id = 1 WHERE 1=1');
        }),
        Migration(2, 3, (database) async {
          await database.execute('ALTER TABLE Session ADD COLUMN model TEXT');
          await database.execute("UPDATE Session SET model = 'gpt-3.5-turbo'");
        }),
        Migration(3, 4, (database) async {
          await database.execute(
            "UPDATE Session SET model = 'moonshot-v1-8k' WHERE model = 'gpt-3.5-turbo'",
          );
        }),
      ])
      .build();
}
