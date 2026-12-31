import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';

/// Unified controller for platform system UI overlay visibility across
/// app startup, settings changes, lifecycle resume, and Reader sessions.
class SystemUiController {
  SystemUiController._();

  static final Set<Object> _immersiveOwners = <Object>{};
  static bool _isAppliedFullscreen = false;
  static bool _hasAppliedOnce = false;

  static bool get isReaderImmersiveActive => _immersiveOwners.isNotEmpty;

  static bool ownsImmersive(Object owner) => _immersiveOwners.contains(owner);

  @visibleForTesting
  static void resetForTest() {
    _immersiveOwners.clear();
    _isAppliedFullscreen = false;
    _hasAppliedOnce = false;
  }

  /// Applies the non-immersive app-level [SystemUiMode] for the current
  /// platform and [Settings.fullscreenMode].
  ///
  /// Only enables fullscreen status-bar hiding on iOS and Android; desktop
  /// platforms always retain [SystemUiMode.edgeToEdge].
  static Future<void> applyAppMode() async {
    final enabled = App.isMobile && appdata.settings.fullscreenMode;
    _isAppliedFullscreen = enabled;
    _hasAppliedOnce = true;
    if (enabled) {
      await SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: const [SystemUiOverlay.bottom],
      );
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  /// Synchronizes system overlays with current settings or an active immersive
  /// Reader session.
  static Future<void> syncSystemUi({bool force = false}) async {
    if (_immersiveOwners.isNotEmpty) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive);
      return;
    }
    final nextFullscreen = App.isMobile && appdata.settings.fullscreenMode;
    if (!force && _hasAppliedOnce && nextFullscreen == _isAppliedFullscreen) {
      return;
    }
    await applyAppMode();
  }

  /// Registers or unregisters an immersive Reader owner. When all immersive
  /// owners exit, restores the app-level mode via [applyAppMode].
  static Future<void> setReaderImmersive(Object owner, bool active) async {
    if (active) {
      _immersiveOwners.add(owner);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersive);
      return;
    }
    _immersiveOwners.remove(owner);
    if (_immersiveOwners.isEmpty) {
      await applyAppMode();
    }
  }
}
