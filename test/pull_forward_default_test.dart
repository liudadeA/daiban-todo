import 'dart:io';

import 'package:daiban/data/store.dart';
import 'package:daiban/logic/dates.dart';
import 'package:daiban/logic/planner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory dir;
  late DateTime now;

  Future<TodoStore> open() async {
    final s = TodoStore(dir: dir, prefs: await SharedPreferences.getInstance(), now: () => now);
    await s.load();
    return s;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pull_fwd_default_');
    SharedPreferences.setMockInitialValues({});
    now = DateTime(2026, 11, 11, 9);
  });
  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  test('默认关闭：新安装不做完成即提前；开启后仍可自动提前', () async {
    final s = await open();
    expect(s.pullForwardEnabled, isFalse);
    expect(s.prefs.getBool(TodoStore.kPullForward), isFalse);
    expect(s.prefs.getBool(TodoStore.kPullForwardMigratedOff), isTrue);

    await s.applyImport(
        s.preview('今天 +408 due:2026-11-11\n明天 +408 due:2026-11-12\n'),
        replace: true);
    expect(await s.complete(s.todo.firstWhere((t) => t.text == '今天')), isNull);
    expect(Planner.todaySet(s.todo, s.today).map((t) => t.text), isEmpty);
    expect(s.todo.single.text, '明天');
    expect(s.todo.single.pulls, isEmpty);
    expect(Ymd.fmt(s.todo.single.due!), '2026-11-12');

    await s.setPullForward(true);
    expect(s.pullForwardEnabled, isTrue);
    await s.applyImport(
        s.preview('今日甲 +数学 due:2026-11-11\n下一批 +数学 due:2026-11-13\n'),
        replace: true);
    final msg = await s.complete(s.todo.firstWhere((t) => t.text == '今日甲'));
    expect(msg, contains('数学 今日任务已完成，已提前下一批'));
    final next = s.todo.firstWhere((t) => t.text == '下一批');
    expect(next.pulls, isNotEmpty);
    expect(Ymd.fmt(next.due!), '2026-11-13');
    expect(Planner.todaySet(s.todo, s.today).map((t) => t.text), ['下一批']);
  });

  test('升级迁移：旧版曾开启也会在首次加载时改为关闭', () async {
    SharedPreferences.setMockInitialValues({
      TodoStore.kPullForward: true,
    });
    final s = await open();
    expect(s.pullForwardEnabled, isFalse);
    expect(s.prefs.getBool(TodoStore.kPullForward), isFalse);
    expect(s.prefs.getBool(TodoStore.kPullForwardMigratedOff), isTrue);

    // 已迁移后，用户再打开会保留
    await s.setPullForward(true);
    final s2 = TodoStore(dir: dir, prefs: await SharedPreferences.getInstance(), now: () => now);
    await s2.load();
    expect(s2.pullForwardEnabled, isTrue);
  });

  test('手动提前下一批在开关关闭时仍可用', () async {
    final s = await open();
    expect(s.pullForwardEnabled, isFalse);
    await s.applyImport(s.preview('A due:2026-11-11\nB due:2026-11-12\n'), replace: true);
    expect(await s.pullNextBatch(), contains('已把 11月12日 的任务提前显示到今天'));
    expect(s.todo.firstWhere((t) => t.text == 'B').pulls, isNotEmpty);
  });
}
