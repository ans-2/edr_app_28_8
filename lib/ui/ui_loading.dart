// lib/ui/ui_loading.dart
import 'package:flutter/foundation.dart';

/// App-wide loading controller with reference counting.
/// Use UiLoading.show()/hide() or UiLoading.wrap(() async { ... }).
class UiLoading {
  UiLoading._();

  static final ValueNotifier<int> _refCount = ValueNotifier<int>(0);

  /// Exposed so overlays/widgets can listen (0 == hidden).
  static ValueListenable<int> get notifier => _refCount;

  static bool get isVisible => _refCount.value > 0;

  static void show() {
    _refCount.value = _refCount.value + 1;
  }

  static void hide() {
    final next = _refCount.value - 1;
    _refCount.value = next < 0 ? 0 : next;
  }

  /// Convenience wrapper that automatically shows/hides.
  static Future<T> wrap<T>(Future<T> Function() task) async {
    show();
    try {
      return await task();
    } finally {
      hide();
    }
  }
}