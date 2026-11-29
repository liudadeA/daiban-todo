import 'dart:convert';
import 'dart:io';

import 'package:daiban/data/focus_store.dart';
import 'package:daiban/data/store.dart';
import 'package:daiban/logic/focus.dart';
import 'package:daiban/platform/pin.dart';
import 'package:daiban/ui/timer_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tmp;
  late DateTime now;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('daiban_pause');
    SharedPreferences.setMockInitialValues({});
    now = DateTime(2026, 11, 12, 9);
  });
  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Future<FocusStore> mk() async => FocusStore(dir: tmp, prefs: await SharedPreferences.getInstance(), now: () => now);
  void adv(int sec) => now = now.add(Duration(seconds: sec));

  group('正向计时暂停', () {
    test('暂停期间时长冻结，继续后接着累计；暂停不算中断', () async {
      final f = await mk();
      await f.load();
      await f.start('数学');
      adv(600);
      expect(await f.pause(), isTrue);
      expect(f.isPaused, isTrue);
      expect(await f.pause(), isFalse);
      adv(300);
      expect(f.elapsedSeconds, 600);
      expect(await f.resume(), isTrue);
      expect(f.isPaused, isFalse);
      adv(120);
      expect(f.elapsedSeconds, 720);
      final rec = await f.stop(interrupted: false);
      expect(rec!.seconds, 720);
      expect(rec.pausedSeconds, 300);
      expect(rec.interrupted, isFalse);
      expect(FocusCalc.all(f.sessions).interrupted, 0);
    });

    test('多次暂停都扣除', () async {
      final f = await mk();
      await f.load();
      await f.start('408');
      adv(100);
      await f.pause();
      adv(50);
      await f.resume();
      adv(200);
      await f.pause();
      adv(70);
      await f.resume();
      adv(30);
      expect(f.elapsedSeconds, 330);
      final rec = await f.stop(interrupted: false);
      expect(rec!.seconds, 330);
      expect(rec.pauses.length, 2);
      expect(rec.pausedSeconds, 120);
    });

    test('暂停中退出：照常记录，暂停时间不计入；退出不计中断次数', () async {
      final f = await mk();
      await f.load();
      await f.start('英语');
      adv(400);
      await f.pause();
      adv(1000);
      final rec = await f.stop(interrupted: true);
      expect(rec!.seconds, 400);
      expect(rec.pausedSeconds, 1000);
      expect(f.isRunning, isFalse);
      expect(f.isPaused, isFalse);
      expect(FocusCalc.all(f.sessions).interrupted, 0);
      expect(FocusCalc.all(f.sessions).seconds, 400);
    });

    test('暂停状态跨重启恢复：暂停中重启仍冻结，继续后正确；记录写入 focus.json', () async {
      var f = await mk();
      await f.load();
      await f.start('数学');
      adv(60);
      await f.pause();
      adv(30);
      await f.resume();
      adv(90);
      await f.pause();
      adv(500);
      f = await mk();
      await f.load();
      expect(f.isRunning, isTrue);
      expect(f.isPaused, isTrue);
      expect(f.runningPauses.length, 1);
      expect(f.elapsedSeconds, 150);
      adv(100);
      expect(f.elapsedSeconds, 150);
      await f.resume();
      adv(50);
      f = await mk();
      await f.load();
      expect(f.isPaused, isFalse);
      expect(f.elapsedSeconds, 200);
      await f.stop(interrupted: false);
      f = await mk();
      await f.load();
      final s = f.sessions.single;
      expect(s.seconds, 200);
      expect(s.pausedSeconds, 630);
      final raw = jsonDecode(await f.file.readAsString()) as Map;
      expect((raw['sessions'] as List).single['pauses'], hasLength(2));
    });

    test('锁屏倒计时不能暂停', () async {
      final f = await mk();
      await f.load();
      await f.startCountdown('数学', const Duration(minutes: 25));
      expect(await f.pause(), isFalse);
      expect(f.isPaused, isFalse);
    });

    test('统计只算有效时长：当日、分布、按小时分布都扣除暂停', () async {
      final s = FocusSession(
        id: 'a',
        category: '数学',
        start: DateTime(2026, 11, 12, 9, 30),
        end: DateTime(2026, 11, 12, 11, 30),
        interrupted: false,
        pauses: [(DateTime(2026, 11, 12, 9, 50), DateTime(2026, 11, 12, 10, 40))],
      );
      expect(s.seconds, 70 * 60);
      expect(FocusCalc.forDay([s], DateTime(2026, 11, 12)).seconds, 70 * 60);
      expect(FocusCalc.all([s]).slices.single.seconds, 70 * 60);
      final h = FocusCalc.hourDistribution([s], 2026, 11);
      expect(h[9], 20 * 60);
      expect(h[10], 20 * 60);
      expect(h[11], 30 * 60);
      expect(h.fold<int>(0, (a, b) => a + b), 70 * 60);
      final back = FocusSession.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>)!;
      expect(back.seconds, 70 * 60);
      // 旧记录没有 pauses 字段：照旧
      final old = FocusSession.fromJson({'id': 'o', 'start': 0, 'end': 60000, 'interrupted': false})!;
      expect(old.seconds, 60);
      expect(old.toJson().containsKey('pauses'), isFalse);
    });
  });

  testWidgets('计时页：暂停按钮切换为继续，暂停时读数冻结，退出后记录不含暂停', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ScreenPin.channel, (c) async {
      if (c.method == 'startPin' || c.method == 'isPinned') return true;
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ScreenPin.channel, null));
    late TodoStore store;
    late FocusStore focus;
    await tester.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      store = TodoStore(dir: tmp, prefs: prefs, now: () => now);
      focus = FocusStore(dir: tmp, prefs: prefs, now: () => now);
      await focus.load();
      await focus.start('数学');
    });
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) {
      return Scaffold(
          body: Center(
              child: TextButton(
                  onPressed: () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => TimerPage(store: store, focus: focus))),
                  child: const Text('go'))));
    })));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('暂停'), findsOneWidget);
    adv(65);
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.widget<Text>(find.byKey(const Key('timer_clock'))).data, '00:01:05');

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('timer_pause')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(focus.isPaused, isTrue);
    expect(find.text('继续'), findsOneWidget);
    expect(find.text('正向计时 · 已暂停'), findsOneWidget);
    adv(600);
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.widget<Text>(find.byKey(const Key('timer_clock'))).data, '00:01:05');
    expect(find.byKey(const Key('timer_wall_clock')), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('timer_pause')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(focus.isPaused, isFalse);
    expect(find.text('暂停'), findsOneWidget);
    adv(10);
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.widget<Text>(find.byKey(const Key('timer_clock'))).data, '00:01:15');

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('timer_pause')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    adv(300);
    await tester.tap(find.byKey(const Key('timer_exit')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('退出并记录'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(focus.sessions.single.seconds, 75);
    expect(focus.sessions.single.pausedSeconds, 900);
    expect(focus.isRunning, isFalse);
  });
}
