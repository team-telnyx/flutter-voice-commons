// VSUP-364 — iOS cellular-to-cellular network switch detection.
//
// The iOS Flutter voice SDK used to miss `.cellular` → `.cellular`
// radio transitions (e.g. 5G SA → NSA handovers) because the only
// connectivity source wired into the underlying `telnyx_webrtc` SDK was
// `Connectivity().onConnectivityChanged`, which collapses every cellular
// radio into the single `ConnectivityResult.mobile` bucket. As a
// result, the SDK's `signaling_health_monitor` saw no change and waited
// through its passive three-second `_signalingHealthyWindow` while the
// socket silently went stale and the call dropped.
//
// The fix wires up a new `telnyx_common/network_monitor` method channel
// and forces a disconnect + reconnect from `TelnyxVoipClient` whenever
// the native iOS side reports a `.cellular` → `.cellular` transition.
//
// These tests exercise *existing* public API (`TelnyxVoipClient`,
// `MethodChannel`, `ConfigHelper`) and observe the new behavioural
// contract: the client must talk to the network-monitor channel and
// must drive a connection-state transition when an iOS-side event
// arrives. They are written to fail on the base commit (where the
// channel and the wiring do not exist) and pass once the fix lands.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:telnyx_common/telnyx_common.dart';
import 'package:telnyx_common/src/utils/config_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // VSUP-364 — TelnyxVoipClient must spin up the
  // `telnyx_common/network_monitor` channel on construction so that the
  // iOS `NetworkMonitor` (NWPathMonitor + radio-access technology) can
  // deliver `.cellular` → `.cellular` transitions back into Dart.
  group('iOS cellular-to-cellular network switch (VSUP-364)', () {
    const channel = MethodChannel('telnyx_common/network_monitor');

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      // Reset any handler from a previous test so each case starts
      // from a clean slate.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test(
      'TelnyxVoipClient starts the native network monitor on construction',
      () async {
        final nativeCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          nativeCalls.add(call);
          return null;
        });

        // Constructing the client must reach across to the native side
        // and ask it to start the NWPathMonitor. On the base commit the
        // wiring does not exist, so `nativeCalls` stays empty.
        final client = TelnyxVoipClient();
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(
          nativeCalls.any((c) => c.method == 'start'),
          isTrue,
          reason: 'TelnyxVoipClient should invoke start on the '
              'telnyx_common/network_monitor method channel so the iOS '
              'NetworkMonitor can begin watching NWPath changes.',
        );

        client.dispose();
      },
    );

    test(
      'iOS cellular-to-cellular transition (5G SA → NSA) drives a '
      'forced reconnect through SessionManager, bypassing the SDK '
      '3-second self-recovery window',
      () async {
        // Wire the channel so the Dart side can call `start`, and so
        // the test messenger can deliver a synthetic event back to the
        // Dart handler that the client installs in `NetworkMonitor.start`.
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async => null);

        final client = TelnyxVoipClient();

        // Give `NetworkMonitor.start()` a chance to register its
        // inbound handler on the channel.
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Persist a credential config so `_forceReconnect` has
        // something to drive — `login()` is not callable in unit tests
        // because the underlying SDK needs a live socket, but
        // `ConfigHelper` is a normal public API.
        await ConfigHelper.saveConfig(
          CredentialConfig(
            sipUser: 'user',
            sipPassword: 'pass',
            sipCallerIDName: 'Test',
            sipCallerIDNumber: '+15551234567',
            logLevel: LogLevel.none,
            debug: false,
          ),
        );

        final states = <TelnyxConnectionState>[];
        final stateSub = client.connectionState.listen(states.add);

        // Simulate the iOS side broadcasting a `.cellular` → `.cellular`
        // transition (5G SA → NSA handover).
        const codec = StandardMethodCodec();
        final encoded = codec.encodeMethodCall(
          const MethodCall(
            'cellularToCellular',
            {'from': 'nrSa', 'to': 'nrNsa'},
          ),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(channel.name, encoded, (_) {});

        // Allow the handler chain (platform message → handler →
        // `_forceReconnect` → `_sessionManager.disconnect` →
        // `_sessionManager.connectWithCredential`) to run.
        await Future<void>.delayed(const Duration(milliseconds: 200));

        // On the base commit the Dart side never installs a handler for
        // this method, so no state transition is ever produced and
        // `states` stays empty. On the candidate, `_forceReconnect`
        // drives the state from `Disconnected` through to `Connecting`
        // (and on to `ConnectionError` in this sandbox because the
        // underlying SDK cannot open a real socket). Either way,
        // something must have been emitted.
        expect(
          states,
          isNotEmpty,
          reason: 'A `.cellular` → `.cellular` transition from iOS must drive '
              'the connection state through `_forceReconnect`. On the '
              'base commit no such path exists and the stream stays '
              'silent.',
        );

        await stateSub.cancel();
        client.dispose();
      },
    );

    test(
      'forced reconnect completes well under the underlying SDK '
      'self-recovery window of 3 seconds (VSUP-364 latency requirement)',
      () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async => null);

        final client = TelnyxVoipClient();
        await Future<void>.delayed(const Duration(milliseconds: 50));

        await ConfigHelper.saveConfig(
          CredentialConfig(
            sipUser: 'user',
            sipPassword: 'pass',
            sipCallerIDName: 'Test',
            sipCallerIDNumber: '+15551234567',
            logLevel: LogLevel.none,
            debug: false,
          ),
        );

        final stopwatch = Stopwatch()..start();
        bool reconnectObserved = false;

        final stateSub = client.connectionState.listen((s) {
          // `Connecting` is the first state the reconnect path emits
          // (the implicit `_updateState(Disconnected())` is a no-op
          // because the initial state is already `Disconnected`).
          if (s is Connecting) {
            reconnectObserved = true;
            stopwatch.stop();
          }
        });

        const codec = StandardMethodCodec();
        final encoded = codec.encodeMethodCall(
          const MethodCall(
            'cellularToCellular',
            {'from': 'nrSa', 'to': 'nrNsa'},
          ),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(channel.name, encoded, (_) {});

        // Poll briefly to give the async handler chain a chance to
        // emit; the assertion is that the round-trip is sub-second, not
        // that it is synchronous.
        for (var i = 0; i < 50 && !reconnectObserved; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }

        expect(
          reconnectObserved,
          isTrue,
          reason: 'The forced reconnect must fire on a cellular-to-cellular '
              'transition.',
        );
        expect(
          stopwatch.elapsed,
          lessThan(const Duration(seconds: 3)),
          reason: 'VSUP-364 mandates that cellular-to-cellular recovery '
              'happens immediately, not after the SDK '
              '`_signalingHealthyWindow` of 3 seconds.',
        );

        await stateSub.cancel();
        client.dispose();
      },
    );
  });
}
