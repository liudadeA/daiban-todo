import 'dart:io';

import 'package:daiban/data/store.dart';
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
    dir = await Directory.systemTemp.createTemp('todo_done_storage_');
    SharedPreferences.setMockInitialValues({});
    now = DateTime(2026, 11, 16, 9);
  });
  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  test('加载时把混在 todo.txt 的已完成迁到 done.txt，未完成从 done.txt 迁回', () async {
    await File('${dir.path}/todo.txt').writeAsString(
        '未完成甲 +408 due:2026-11-16\n'
        'x 2026-11-15 混在待办里的已完成 +408 due:2026-11-15\n');
    await File('${dir.path}/done.txt').writeAsString(
        'x 2026-11-14 正常已完成 +数学 due:2026-11-14\n'
        '误入已完成的未完成 +数学 due:2026-11-17\n');

    final s = await open();
    expect(s.todo.map((t) => t.text), ['未完成甲', '误入已完成的未完成']);
    expect(s.done.map((t) => t.text), ['混在待办里的已完成', '正常已完成']);
    expect(s.todo.every((t) => !t.done), isTrue);
    expect(s.done.every((t) => t.done), isTrue);

    final todoText = await File('${dir.path}/todo.txt').readAsString();
    final doneText = await File('${dir.path}/done.txt').readAsString();
    expect(todoText, contains('未完成甲'));
    expect(todoText, contains('误入已完成的未完成'));
    expect(todoText, isNot(contains('混在待办里的已完成')));
    expect(RegExp(r'^x ', multiLine: true).hasMatch(todoText), isFalse);
    expect(doneText, contains('混在待办里的已完成'));
    expect(doneText, contains('正常已完成'));
    expect(doneText, isNot(contains('误入已完成的未完成')));

    final s2 = await open();
    expect(s2.todo.map((t) => t.text), ['未完成甲', '误入已完成的未完成']);
    expect(s2.done.map((t) => t.text), ['混在待办里的已完成', '正常已完成']);
  });

  test('覆盖待办不重写 done.txt；重启后已完成仍在', () async {
    var s = await open();
    await s.applyImport(
        s.preview('旧408 +408 due:2026-11-16\n'
            '旧数学 +数学 due:2026-11-16\n'
            'x 2026-11-15 旧408已完成 +408 due:2026-11-15\n'
            'x 2026-11-15 旧数学已完成 +数学 due:2026-11-15\n'),
        replace: true);
    s = await open();
    final beforeDoneFile = await File('${dir.path}/done.txt').readAsString();
    final beforeDoneLines = s.done.map((t) => t.toLine()).toList();
    expect(beforeDoneLines.length, 2);

    await s.applyImport(
        s.preview('新408 +408 due:2026-11-20\n新数学 +数学 due:2026-11-21\n'),
        replace: true);

    expect(await File('${dir.path}/done.txt').readAsString(), beforeDoneFile);
    expect(s.done.map((t) => t.toLine()).toList(), beforeDoneLines);
    expect(s.todo.map((t) => t.text), ['新408', '新数学']);
    expect(s.todo.any((t) => t.text.startsWith('旧')), isFalse);

    s = await open();
    expect(s.done.map((t) => t.toLine()).toList(), beforeDoneLines);
    expect(await File('${dir.path}/done.txt').readAsString(), beforeDoneFile);
    expect(s.todo.map((t) => t.text), ['新408', '新数学']);
  });

  test('覆盖待办即使导入文件含已完成行，也不删除原有已完成', () async {
    var s = await open();
    await s.applyImport(
        s.preview('旧待办 +408 due:2026-11-16\n'
            'x 2026-11-15 原有已完成 +408 due:2026-11-15\n'),
        replace: true);
    final kept = s.done.single.toLine();

    await s.applyImport(
        s.preview('新待办 +408 due:2026-11-20\n'
            'x 2026-11-16 导入带来的已完成 +408 due:2026-11-16\n'),
        replace: true);

    expect(s.todo.map((t) => t.text), ['新待办']);
    expect(s.done.map((t) => t.text), ['原有已完成', '导入带来的已完成']);
    expect(s.done.map((t) => t.toLine()), contains(kept));

    s = await open();
    expect(s.done.map((t) => t.text), ['原有已完成', '导入带来的已完成']);
    expect(s.todo.map((t) => t.text), ['新待办']);
  });

  test('完成任务从待办文件移到已完成文件', () async {
    var s = await open();
    await s.applyImport(s.preview('要完成 +408 due:2026-11-16\n还在 +408 due:2026-11-17\n'), replace: true);
    final item = s.todo.firstWhere((t) => t.text == '要完成');
    await s.complete(item);

    expect(s.todo.map((t) => t.text), ['还在']);
    expect(s.done.map((t) => t.text), ['要完成']);
    final todoText = await File('${dir.path}/todo.txt').readAsString();
    final doneText = await File('${dir.path}/done.txt').readAsString();
    expect(todoText, contains('还在'));
    expect(todoText, isNot(contains('要完成')));
    expect(doneText, contains('要完成'));

    s = await open();
    expect(s.todo.map((t) => t.text), ['还在']);
    expect(s.done.map((t) => t.text), ['要完成']);
  });
}
