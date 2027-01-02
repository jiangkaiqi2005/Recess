import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 等待异步 Provider 发出满足 [predicate] 的数据快照。
Future<T> waitForAsyncData<T>(
  ProviderContainer container,
  ProviderListenable<AsyncValue<T>> provider,
  bool Function(T value) predicate, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final current = container.read(provider);
  if (current.hasValue && predicate(current.requireValue)) {
    return current.requireValue;
  }
  final completer = Completer<T>();
  final sub = container.listen(provider, (_, next) {
    if (!completer.isCompleted &&
        next.hasValue &&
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
