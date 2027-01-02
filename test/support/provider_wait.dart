import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

bool _isSettledData<T>(AsyncValue<T> value) =>
    !value.isLoading && !value.hasError && value.hasValue;

/// 等待异步 Provider 发出已落稳且满足 [predicate] 的数据快照
/// （不接受 `isLoading` 或 `hasError` 残留的旧 `hasValue`）。
Future<T> waitForAsyncData<T>(
  ProviderContainer container,
  ProviderListenable<AsyncValue<T>> provider,
  bool Function(T value) predicate, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final current = container.read(provider);
  if (_isSettledData(current) && predicate(current.requireValue)) {
    return current.requireValue;
  }
  final completer = Completer<T>();
  final sub = container.listen(provider, (_, next) {
    if (!completer.isCompleted &&
        _isSettledData(next) &&
        predicate(next.requireValue)) {
      completer.complete(next.requireValue);
    }
  });
  try {
    return await completer.future.timeout(timeout);
  } finally {
    sub.close();
  }
}

/// 在 widget 测试（`FakeAsync`）中推进真实事件循环与帧泵送，直到异步 Provider
/// 发出已落稳且满足 [predicate] 的数据快照；超时立即失败而非静默退出。
Future<T> pumpUntilAsyncData<T>(
  WidgetTester tester,
  ProviderContainer container,
  ProviderListenable<AsyncValue<T>> provider,
  bool Function(T value) predicate, {
  int maxAttempts = 100,
  Duration step = const Duration(milliseconds: 5),
}) async {
  for (var i = 0; i < maxAttempts; i++) {
    final current = container.read(provider);
    if (_isSettledData(current) && predicate(current.requireValue)) {
      return current.requireValue;
    }
    await tester.runAsync(() => Future<void>.delayed(step));
    await tester.pump();
  }
  final last = container.read(provider);
  fail('Timed out waiting for settled AsyncData on $provider; last=$last');
}

/// 等待同步 Provider 发出满足 [predicate] 的值。
Future<T> waitForProviderValue<T>(
  ProviderContainer container,
  ProviderListenable<T> provider,
  bool Function(T value) predicate, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final current = container.read(provider);
  if (predicate(current)) return current;
  final completer = Completer<T>();
  final sub = container.listen(provider, (_, next) {
    if (!completer.isCompleted && predicate(next)) {
      completer.complete(next);
    }
  });
  try {
    return await completer.future.timeout(timeout);
  } finally {
    sub.close();
  }
}
