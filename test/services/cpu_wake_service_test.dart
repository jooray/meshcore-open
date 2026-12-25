import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/services/cpu_wake_service.dart';
import 'package:meshcore_open/utils/platform_info.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('meshcore_open/cpu_wake');
  final service = CpuWakeService.instance;
  late List<(String, int)> holds;

  setUp(() {
    holds = [];
    PlatformInfo.debugIsAndroidOverride = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = call.arguments as Map;
          holds.add((args['reason'] as String, args['millis'] as int));
          return true;
        });
  });

  tearDown(() {
    PlatformInfo.debugIsAndroidOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('a shorter hold does not cut a longer one', () async {
    service.hold('a', const Duration(seconds: 60));
    service.hold('a', const Duration(seconds: 5));
    service.hold('a', const Duration(seconds: 90));
    await pumpEventQueue();
    expect(holds, [('a', 60000), ('a', 90000)]);
  });

  test('release leaves only the tail, once', () async {
    service.hold('b', const Duration(seconds: 60));
    service.release('b');
    service.release('b');
    await pumpEventQueue();
    expect(holds, [
      ('b', 60000),
      ('b', CpuWakeService.releaseTail.inMilliseconds),
    ]);
  });

  test('a new hold works after a release', () async {
    service.hold('c', const Duration(seconds: 60));
    service.release('c');
    service.hold('c', const Duration(seconds: 10));
    await pumpEventQueue();
    expect(holds.last, ('c', 10000));
  });

  test('releasing a reason that is not held does nothing', () async {
    service.release('d');
    await pumpEventQueue();
    expect(holds, isEmpty);
  });

  test('does nothing outside Android', () async {
    PlatformInfo.debugIsAndroidOverride = false;
    service.hold('e', const Duration(seconds: 10));
    await pumpEventQueue();
    expect(holds, isEmpty);
  });
}
