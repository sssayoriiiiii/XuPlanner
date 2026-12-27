// Local experiment only. No credentials, personal DB or network access.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xu_flutter/store.dart';
import 'package:xu_flutter/exchange.dart';

Parcel packet(LocalStore s) {
  final p = s.prepare(s.load(), 'Windows');
  s.sent(p);
  return Parcel.parse(p.bytes());
}

void main() {
  late Directory temp;
  late LocalStore pc, phone;
  late Parcel initial;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('xu_sync_probe_');
    pc = LocalStore.open('${temp.path}/pc');
    phone = LocalStore.open('${temp.path}/mobile');
    final d = Draft(blank())..put(item(0, '英语作业'));
    pc.commit(d.raw);
    initial = packet(pc);
    phone.accept(phone.compare(phone.load(), initial));
  });
  tearDown(() {
    pc.close();
    phone.close();
    temp.deleteSync(recursive: true);
  });

  void due(int day) {
    final d = Draft(pc.load());
    d.at(1)['due'] = day;
    pc.commit(d.raw);
  }

  void finishOffline() {
    final d = Draft(phone.load());
    finishOnce(d.at(1), true, 3);
    phone.commit(d.raw);
    phone.close();
    phone = LocalStore.open('${temp.path}/mobile');
    expect(phone.load().nodes[1]!.done, isTrue);
  }

  test('电脑改截止日、手机离线勾选并重启，往返合并不重复', () {
    due(5);
    finishOffline();
    final plan = phone.compare(phone.load(), packet(pc));
    expect(plan.conflicts, 0);
    phone.accept(plan);
    final out = packet(phone);
    pc.accept(pc.compare(pc.load(), out));
    for (final s in [pc, phone]) {
      final task = s.load().nodes.values.single;
      expect(task.due, 5);
      expect(task.done, true);
    }
    expect(() => pc.compare(pc.load(), out), throwsFormatException);
  });

  test('两个不同的截止日不能静默覆盖', () {
    due(5);
    final d = Draft(phone.load());
    d.at(1)['due'] = 6;
    phone.commit(d.raw);
    final plan = phone.compare(phone.load(), packet(pc));
    expect(plan.conflicts, 1);
    expect(() => phone.accept(plan), throwsFormatException);
    expect(phone.load().nodes[1]!.due, 6);
  });

  test('手动交换第11次已无共同历史，单独固定基线后可跨过轮换', () {
    // Keep a durable common ancestor apart from the last ten transfers.
    phone.write('probeBase', base64Encode(initial.bytes()));
    finishOffline();
    late Parcel latest;
    for (var i = 1; i <= 11; ++i) {
      due(i);
      latest = packet(pc);
      expect(phone.compare(phone.load(), latest).related, i <= 10);
    }
    expect(phone.compare(phone.load(), latest).ready, false);
    final base = Parcel.parse(base64Decode(phone.read('probeBase')!));
    final plan = ExchangePlan(
      phone.prepare(phone.load(), 'Android').data,
      latest,
      base.data,
      phone.revision,
    );
    expect(plan.conflicts, 0);
    final task = phone.accept(plan).nodes.values.single;
    expect(task.due, 11);
    expect(task.done, true);
  });

  test('整库恢复使原手动交换身份和对照记录失效', () {
    final device = phone.deviceId;
    phone.commit(Draft(phone.load()).raw, checkpoint: '模拟编辑');
    phone.restoreCheckpoint();
    expect(phone.deviceId, isNot(device));
    expect(phone.exchanges, isEmpty);
  });
}
