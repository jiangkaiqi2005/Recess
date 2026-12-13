import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 记录实际发往 Android 的最后一次同步参数。
Map<String, Object?> captureWidgetSync({bool Function()? onSync}) {
  const channel = MethodChannel('io.github.jiangkaiqi2005.recess/widget');
  final messenger = TestWidgetsFlutterBinding.ensureInitialized()
      .defaultBinaryMessenger;
  final data = <String, Object?>{};
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method != 'sync') throw MissingPluginException(call.method);
    data
      ..clear()
      ..addAll((call.arguments as Map).cast<String, Object?>());
    return onSync?.call() ?? true;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return data;
}
