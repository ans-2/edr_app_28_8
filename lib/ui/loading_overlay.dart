// lib/ui/loading_overlay.dart
import 'package:flutter/material.dart';
import 'package:edr_app/ui/ui_loading.dart';

/// Full-screen modal overlay that listens to UiLoading.notifier.
/// Add a single <LoadingOverlay/> at the app root (via MaterialApp.builder).
class LoadingOverlay extends StatelessWidget {
  const LoadingOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: UiLoading.notifier,
      builder: (context, count, _) {
        final visible = count > 0;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: !visible
              ? const SizedBox.shrink()
              : Stack(
                  key: const ValueKey('app-loading-overlay'),
                  children: [
                    // Blocks interactions with everything underneath
                    ModalBarrier(
                      dismissible: false,
                      color: Colors.black.withOpacity(0.35),
                    ),
                    const Center(
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: CircularProgressIndicator(strokeWidth: 3),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}