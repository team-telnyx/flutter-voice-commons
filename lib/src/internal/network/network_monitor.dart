import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridges the iOS `NetworkMonitor` (NWPathMonitor + NWInterface radio
/// access technology) into the Dart layer.
///
/// On iOS, `Connectivity().onConnectivityChanged` only reports broad
/// categories (`wifi` / `cellular` / `none`). It cannot tell the difference
/// between 5G SA and 5G NSA, or between LTE and 5G NSA — all of those
/// collapse into the single `ConnectivityResult.mobile` bucket. As a
/// result, the underlying `telnyx_webrtc` SDK sees the same connectivity
/// result before and after a 5G SA → NSA handover and waits through its
/// three-second `_signalingHealthyWindow` (see
/// `signaling_health_monitor.dart` in `telnyx_webrtc`) before attempting
/// any recovery. During that window the socket is stale and the call
/// drops silently (VSUP-364).
///
/// The native iOS side runs an `NWPathMonitor` that inspects
/// `NWInterface.RadioAccessTechnology` (`.nrSa`, `.nrNsa`, `.lte`, …)
/// every time the radio flips while the path stays on the cellular
/// interface. Whenever the new radio is still cellular — i.e. a
/// `.cellular` → `.cellular` transition (5G SA → NSA, LTE → 5G NSA,
/// etc.) — the native side invokes `cellularToCellular` on this
/// channel. The Dart side forwards that into a callback so the higher
/// layer can bypass the SDK's passive three-second window and force a
/// disconnect + reconnect with the stored credentials.
///
/// The channel is bi-directional at the API surface but in practice the
/// Dart side only listens: it sends `start` / `stop` so the native side
/// can spin the `NWPathMonitor` up/down with the rest of the
/// `TelnyxVoipClient` lifecycle, and the native side pushes
/// `cellularToCellular` events back. On platforms where the native side
/// is absent (Android, web, unit tests with no handler) the `start`
/// call surfaces a `MissingPluginException` that we swallow.
class NetworkMonitor {
  /// Name of the [MethodChannel] used to talk to the iOS native monitor.
  ///
  /// Kept package-private-by-convention; only `TelnyxVoipClient` is
  /// expected to instantiate this class.
  static const String channelName = 'telnyx_common/network_monitor';

  final MethodChannel _channel;
  final Future<void> Function() _onCellularToCellularTransition;

  bool _started = false;

  /// Creates a [NetworkMonitor].
  ///
  /// [onCellularToCellularTransition] is invoked whenever the native
  /// side reports a `.cellular` → `.cellular` transition. The
  /// callback runs in the microtask scheduled by the platform channel;
  /// implementations should keep it short or schedule any heavy work
  /// asynchronously.
  ///
  /// [channel] defaults to [channelName] and is exposed so tests can
  /// inject a [MethodChannel] backed by the test messenger.
  NetworkMonitor({
    required Future<void> Function() onCellularToCellularTransition,
    MethodChannel? channel,
  })  : _onCellularToCellularTransition = onCellularToCellularTransition,
        _channel = channel ?? const MethodChannel(channelName);

  /// Starts the native monitor and registers the inbound handler.
  ///
  /// Idempotent — calling [start] more than once is a no-op. The
  /// native side is told to start via `invokeMethod('start')`; on
  /// platforms without a native implementation this surfaces a
  /// `MissingPluginException` which we intentionally swallow so the
  /// rest of the SDK keeps working.
  Future<void> start() async {
    if (_started) return;
    _started = true;

    _channel.setMethodCallHandler(_handleMethodCall);
    try {
      await _channel.invokeMethod<void>('start');
    } on MissingPluginException catch (e) {
      // Native side absent (Android, web, unit-test sandbox). The Dart
      // side is still wired up so platform-channel mocks used in tests
      // can drive the handler, but there is nothing native to start.
      _started = false;
      debugPrint(
        'NetworkMonitor: no native implementation registered ($e); '
        'continuing with Dart-only handler.',
      );
    } on PlatformException catch (e) {
      _started = false;
      debugPrint('NetworkMonitor: native start failed: $e');
    }
  }

  /// Stops the native monitor and detaches the inbound handler.
  ///
  /// Mirrors [start]; safe to call multiple times. `MissingPluginException`
  /// is swallowed for the same reason as in [start].
  Future<void> stop() async {
    if (!_started) return;
    _started = false;

    _channel.setMethodCallHandler(null);
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException catch (_) {
      // Native side absent — nothing to stop.
    } on PlatformException catch (e) {
      debugPrint('NetworkMonitor: native stop failed: $e');
    }
  }

  /// Dispatches method calls pushed by the native side.
  ///
  /// Public-by-`@visibleForTesting` so the test messenger can drive
  /// the same code path the native side would; not intended for use by
  /// application code.
  @visibleForTesting
  Future<dynamic> handleMethodCall(MethodCall call) => _handleMethodCall(call);

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'cellularToCellular':
        final args = call.arguments;
        final from = args is Map ? args['from']?.toString() : null;
        final to = args is Map ? args['to']?.toString() : null;
        debugPrint(
          'NetworkMonitor: cellular-to-cellular transition detected '
          '($from → $to); forcing reconnect.',
        );
        await _onCellularToCellularTransition();
        return null;
      default:
        throw MissingPluginException(
          'NetworkMonitor has no handler for method "${call.method}"',
        );
    }
  }
}
