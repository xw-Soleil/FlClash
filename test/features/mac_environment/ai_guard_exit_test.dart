import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/ai_guard_exit.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

Group _group(String name, String? now, List<String> all) => Group(
  name: name,
  type: GroupType.Selector,
  now: now,
  all: [for (final proxy in all) Proxy(name: proxy, type: 'Socks5')],
);

Group _guard(String now) =>
    _group(aiGuardGroupName, now, ['REJECT', 'us-1', 'jp-1']);

void main() {
  test('the guard group starts on the proxy the profile AI group reaches '
      'through nested picks', () {
    final groups = [
      _group('🚀 节点选择', 'us-1', ['us-1', 'jp-1', 'DIRECT']),
      _group('🤖 AI 服务', '🚀 节点选择', ['🚀 节点选择', 'DIRECT']),
      _guard('REJECT'),
    ];
    expect(aiGuardExitSeed(groups), 'us-1');
  });

  test('no start when the AI group ends in a built-in, names a proxy the '
      'guard does not hold, or there is no AI group at all', () {
    expect(
      aiGuardExitSeed([
        _group('OpenAI', 'DIRECT', ['us-1', 'DIRECT']),
        _guard('REJECT'),
      ]),
      isNull,
    );
    expect(
      aiGuardExitSeed([
        _group('Claude', 'home', ['home']),
        _guard('REJECT'),
      ]),
      isNull,
    );
    expect(
      aiGuardExitSeed([
        _group('MAIN', 'us-1', ['us-1']),
        _group('Proxy', 'us-1', ['us-1']),
        _guard('REJECT'),
      ]),
      isNull,
    );
    expect(
      aiGuardExitSeed([
        _group('🤖 AI', 'us-1', ['us-1']),
      ]),
      isNull,
    );
  });

  test('the AI exit is the guard group pick, and none while it blocks', () {
    expect(aiGuardExitOf([_guard('jp-1')]), 'jp-1');
    expect(aiGuardExitOf([_guard('REJECT')]), isNull);
    expect(aiGuardExitOf([]), isNull);
  });
}
