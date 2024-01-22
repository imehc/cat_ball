import 'package:flutter_test/flutter_test.dart';

import 'package:cat_ball/models/session.dart';
import 'package:cat_ball/data/dao/session_dao.dart';
import 'package:cat_ball/data/database.dart';
import 'package:openai_api/openai_api.dart';

void main() {
  late AppDatabase db;
  late SessionDao sessionDao;

  setUp(() async {
    db = await $FloorAppDatabase.inMemoryDatabaseBuilder().build();
    sessionDao = db.sessionDao;
  });

  // 插入对话测试
  test("create session", () async {
    final session = Session(title: 'hello', model: Models.gpt3_5Turbo);
    final r = await sessionDao.upsertSession(session);
    expect(r, 1);
    final s = await sessionDao.findSessionById(r);
    expect(
        s,
        isA<Session>()
            .having((p0) => p0.id, 'id不正确', equals(1))
            .having((p0) => p0.title, 'title不正确', session.title));
  });

  // 删除对话测试
  test('delete session', () async {
    final session = Session(title: 'hello', model: Models.gpt3_5Turbo);
    final r = await sessionDao.upsertSession(session);
    expect(r, isNotNull);
    await sessionDao.deleteSession(session.copyWith(id: r));

    final s = await sessionDao.findSessionById(r);
    expect(s, isNull);
  });
}
