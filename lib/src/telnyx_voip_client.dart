import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:telnyx_common/telnyx_common.dart';
import 'package:telnyx_webrtc/model/push_notification.dart';
import 'package:telnyx_webrtc/telnyx_client.dart';
import 'package:telnyx_common/src/internal/session/session_manager.dart';
import 'package:telnyx_common/src/internal/calls/call_state_controller.dart';
import 'package:telnyx_common/src/internal/push/push_notification_manager.dart';
import 'package:telnyx_common/src/internal/callkit/callkit_manager.dart';
import 'package:telnyx_common/src/internal/network/network_monitor.dart';
import 'package:telnyx_common/src/utils/config_helper.dart';
import 'package:telnyx_common/src/utils/config_token_copier.dart';

/// The main public interface for the telnyx_common module.
///
/// This class serves as the Façade for the entire module, providing a simplified
/// API that completely hides the underlying complexity. It is the sole entry point
/// for developers using the telnyx_common package.
///
/// The TelnyxVoipClient is designed to be state-management agnostic, exposing
/// all observable state via Dart's native Stream<T>. This allows developers to
/// integrate it into their chosen state management solution naturally.
class TelnyxVoipClient {
  // Internal components
  late final SessionManager _sessionManager;
  late final CallStateController _callStateController;
  PushNotificationManager? _pushNotificationManager;
  CallKitManager? _callKitManager;
  NetworkMonitor? _networkMonitor;

  // Configuration
  final PushNotificationManagerConfig _pushConfig;
  final bool _isBackgroundClient;
  bool _disposed = false;

  // Store configuration for push notification handling
  // ignore: unused_field
  Config? _storedConfig;

  /// Set when a token refresh arrives while a session is live; applied on
  /// the next login (see [_handleTokenRefresh]).
  String? _pendingPushTokenUpdate;

  /// Broadcasts tokens deferred while a session was live (see
  /// [onPushTokenDeferred]) so hosts can surface the pending state in their UI.
  final StreamController<String> _deferredPushTokenController =
      StreamController<String>.broadcast();
  // ignore: unused_field
  PushMetaData? _storedPushMetaData;
  // ignore: unused_field
  Map<String, dynamic>? _storedPushPayload;

  // Flag to track if we're waiting for an invite after accepting from terminated state
  bool _waitingForInvite = false;

  /// Creates a new TelnyxVoipClient instance.
  ///
  /// [enableNativeUI] - Whether to enable native call UI integration.
  /// When enabled, the client will automatically show native incoming call
  /// screens and manage call UI through the system's call interface.
  ///
  /// [enableBackgroundHandling] - Whether to enable background push notification handling.
  ///
  /// [notificationConfig] - Optional configuration for notification display.
  ///
  /// [customTokenProvider] - Optional custom push token provider. If not provided,
  /// push token functionality will be utilize the [DefaultPushTokenProvider].
  ///
  /// [isBackgroundClient] - Whether this is a temporary background client created
  /// for handling push notifications when the app is terminated. Specifically around decline,
  /// where you don't want the entire app to launch. Background clients
  /// should be disposed after use, while main app clients should persist.
  TelnyxVoipClient({
    bool enableNativeUI = false,
    bool enableBackgroundHandling = true,
    NotificationConfig? notificationConfig,
    PushTokenProvider? customTokenProvider,
    bool isBackgroundClient = false,
  })  : _pushConfig = PushNotificationManagerConfig(
          enableNativeUI: enableNativeUI,
          enableBackgroundHandling: enableBackgroundHandling,
          notificationConfig: notificationConfig,
          customTokenProvider:
              customTokenProvider ?? DefaultPushTokenProvider(),
        ),
        _isBackgroundClient = isBackgroundClient {
    _initializeComponents();
  }

  /// Stream of connection state changes.
  ///
  /// Emits the current status of the connection to the Telnyx backend.
  /// Values include connecting, connected, disconnected, and error states.
  /// Listen to this to show connection indicators in your UI.
  Stream<TelnyxConnectionState> get connectionState =>
      _sessionManager.connectionState;

  /// Emits a push token that was refreshed while a session was live and
  /// therefore deferred to the next [login]/[loginWithToken] (see
  /// [_handleTokenRefresh]). Hosts should surface this in their UI (e.g. a
  /// banner) or trigger a controlled re-login when appropriate; the deferred
  /// token is applied automatically on the next login. The stream is a
  /// broadcast stream, so multiple listeners are supported and there is no
  /// buffering — listen before the refresh can occur (e.g. right after
  /// constructing the client).
  Stream<String> get onPushTokenDeferred => _deferredPushTokenController.stream;

  /// Stream of connection metrics updates.
  ///
  /// Emits comprehensive connection quality metrics including:
  /// - Overall quality assessment (excellent/good/fair/poor)
  /// - Ping interval metrics (current, average, min, max)
  /// - Jitter measurements (variation in ping intervals)
  /// - Success rate and missed ping counts
  ///
  /// Use this to monitor the quality of the WebSocket connection to the
  /// Telnyx backend. Metrics are updated periodically during an active connection.
  Stream<SocketConnectionMetrics> get connectionMetrics =>
      _sessionManager.connectionMetrics;

  /// Stream of all current calls.
  ///
  /// Emits a list of all current Call objects. Use this for applications
  /// that need to support multiple simultaneous calls (e.g., call waiting,
  /// conference calls).
  Stream<List<Call>> get calls => _callStateController.calls;

  /// Stream of the currently active call.
  ///
  /// A convenience stream that emits the currently active Call object.
  /// It emits null when no call is in progress. Ideal for applications
  /// that only handle a single call at a time.
  Stream<Call?> get activeCall => _callStateController.activeCall;

  /// Stream of the latest client state observed for a call.
  ///
  /// For outgoing calls, this emits the [clientState] supplied to [newCall].
  /// For incoming calls, this emits the client state when the underlying
  /// Telnyx call exposes it.
  Stream<String?> get clientState => _callStateController.clientState;

  /// Current connection state (synchronous access).
  TelnyxConnectionState get currentConnectionState =>
      _sessionManager.currentState;

  /// Current connection metrics (synchronous access).
  SocketConnectionMetrics? get currentConnectionMetrics =>
      _sessionManager.currentMetrics;

  /// Current list of calls (synchronous access).
  List<Call> get currentCalls => _callStateController.currentCalls;

  /// Current active call (synchronous access).
  Call? get currentActiveCall => _callStateController.currentActiveCall;

  /// Current client state (synchronous access).
  String? get currentClientState => _callStateController.currentClientState;

  /// Current push token (synchronous access).
  String? get currentPushToken => _pushNotificationManager?.currentToken;

  /// Current session ID (UUID) for this connection.
  String get sessionId => _sessionManager.sessionId;

  /// Disables push notifications for the current session.
  ///
  /// This method sends a request to the Telnyx backend to disable push
  /// notifications for the current registered device/session.
  void disablePushNotifications() {
    _sessionManager.disablePushNotifications();
  }

  /// Connects to the Telnyx platform using credential authentication.
  ///
  /// [config] - The credential configuration containing SIP username and password.
  ///
  /// Returns a Future that completes when the connection attempt is initiated.
  /// Listen to [connectionState] to monitor the actual connection status.
  Future<void> login(CredentialConfig config) async {
    if (_disposed) throw StateError('TelnyxVoipClient has been disposed');

    // Initialize push notification manager if not already done.
    // This must happen BEFORE login so the push token is available
    // to inject into the config.
    await _ensurePushNotificationManagerInitialized();

    // Inject the push token into the config if the caller didn't
    // provide one. Without this, the core SDK sends a login without
    // pushDeviceToken, and inbound calls won't trigger push
    // notifications (VSUP-282).
    final pushToken = _resolvePushTokenForLogin(config.notificationToken);
    final effectiveConfig = (pushToken != null)
        ? credentialConfigWithToken(config, pushToken)
        : config;

    // Store the configuration for push notification handling
    _storedConfig = effectiveConfig;
    await ConfigHelper.saveConfig(effectiveConfig);

    await _sessionManager.connectWithCredential(effectiveConfig);
  }

  /// Connects to the Telnyx platform using token authentication.
  ///
  /// [config] - The token configuration containing the authentication token.
  ///
  /// Returns a Future that completes when the connection attempt is initiated.
  /// Listen to [connectionState] to monitor the actual connection status.
  Future<void> loginWithToken(TokenConfig config) async {
    if (_disposed) throw StateError('TelnyxVoipClient has been disposed');

    // Initialize push notification manager if not already done.
    // This must happen BEFORE login so the push token is available
    // to inject into the config (VSUP-282).
    await _ensurePushNotificationManagerInitialized();

    // Inject the push token into the config if the caller didn't
    // provide one. Without this, the core SDK sends a login without
    // pushDeviceToken, and inbound calls won't trigger push
    // notifications.
    final pushToken = _resolvePushTokenForLogin(config.notificationToken);
    final effectiveConfig =
        (pushToken != null) ? tokenConfigWithToken(config, pushToken) : config;

    // Store the configuration for push notification handling
    _storedConfig = effectiveConfig;
    await ConfigHelper.saveConfig(effectiveConfig);

    await _sessionManager.connectWithToken(effectiveConfig);
  }

  /// Attempts to log in using a configuration stored on the device.
  ///
  /// This is useful for automatically reconnecting when the app starts.
  /// Returns `true` if a stored configuration was found and a login attempt
  /// was initiated, `false` otherwise.
  Future<bool> loginFromStoredConfig() async {
    if (_disposed) throw StateError('TelnyxVoipClient has been disposed');

    final config = await ConfigHelper.getConfig();
    if (config != null) {
      debugPrint(
          'TelnyxVoipClient: Found stored config, attempting to log in...');
      if (config is CredentialConfig) {
        await login(config);
      } else if (config is TokenConfig) {
        await loginWithToken(config);
      }
      return true;
    } else {
      debugPrint('TelnyxVoipClient: No stored config found.');
      return false;
    }
  }

  /// Disconnects from the Telnyx platform.
  ///
  /// This method terminates the connection, ends any active calls, and
  /// cleans up all related resources.
  Future<void> logout() async {
    if (_disposed) return;

    // Clear stored configuration
    _storedConfig = null;
    _storedPushMetaData = null;
    _storedPushPayload = null;
    _waitingForInvite = false;
    // A deferred token belongs to the ended session; never let it leak into
    // a future login.
    _pendingPushTokenUpdate = null;

    await _sessionManager.disconnect();
  }

  /// Returns a list of audio codecs supported by WebRTC for this device.
  ///
  /// This method queries the native WebRTC RTP sender capabilities API to retrieve
  /// the actual audio codecs supported by the WebRTC library. This lightweight query
  /// uses the platform's built-in codec discovery without creating any peer connections.
  /// The returned codec list matches exactly what WebRTC will use during actual calls.
  ///
  /// **Common codecs** returned include: Opus, PCMU, PCMA, G722, RED, CN, and telephone-event.
  ///
  /// **Usage**:
  /// - Call this method **before** initiating a call to get the list of supported WebRTC codecs
  /// - Use the returned list to construct your preferred codec order
  /// - Pass your preferences to [newCall] via the `preferredCodecs` parameter
  ///
  /// Returns a [Future<List<AudioCodec>>] containing the audio codecs supported by the device.
  /// Returns an empty list if codec detection fails.
  ///
  /// Example:
  /// ```dart
  /// // Query supported codecs before making a call
  /// final supportedCodecs = await telnyxClient.getSupportedAudioCodecs();
  /// print('WebRTC supports: ${supportedCodecs.map((c) => c.mimeType)}');
  ///
  /// // Prefer Opus, then PCMU as fallback
  /// final preferredCodecs = supportedCodecs.where(
  ///   (c) => c.mimeType == 'audio/opus' || c.mimeType == 'audio/PCMU'
  /// ).toList();
  ///
  /// // Use in call
  /// final call = await voipClient.newCall(
  ///   destination: 'sip:destination',
  ///   preferredCodecs: preferredCodecs,
  /// );
  /// ```
  Future<List<AudioCodec>> getSupportedAudioCodecs() async {
    if (_disposed) throw StateError('TelnyxVoipClient has been disposed');
    return await _sessionManager.telnyxClient.getSupportedAudioCodecs();
  }

  /// Initiates a new outgoing call.
  ///
  /// [destination] - The destination number or SIP URI to call.
  /// [preferredCodecs] - Optional list of preferred audio codecs in order of preference.
  ///   Use [getSupportedAudioCodecs] to query available codecs first.
  ///   If any codec in the list is not supported by the platform or remote party,
  ///   the system will automatically fall back to a supported codec.
  /// [debug] - Optional flag to enable call quality metrics for this call. When enabled, the onCallQualityMetrics callback will be triggered on the call object.
  /// [clientState] - Optional application-defined string propagated to the
  ///   Telnyx backend with the invite. Useful for correlating application
  ///   state across push/reconnect flows. Defaults to `'State'`.
  ///
  /// Returns a Future that completes with the Call object once the
  /// invitation has been sent. The call's state can be monitored through
  /// the returned Call object's streams.
  Future<Call> newCall({
    required String destination,
    List<AudioCodec>? preferredCodecs,
    bool debug = false,
    String clientState = 'State',
  }) async {
    if (_disposed) throw StateError('TelnyxVoipClient has been disposed');

    final call = await _callStateController.newCall(
      destination,
      debug,
      preferredCodecs: preferredCodecs,
      clientState: clientState,
    );

    return call;
  }

  /// This is the unified entry point for all push notifications. It intelligently
  /// determines whether to show a new incoming call UI or to process an already
  /// actioned (accepted/declined) call upon app launch.
  Future<void> handlePushNotification(Map<String, dynamic> payload) async {
    if (_disposed) throw StateError('TelnyxVoipClient has been disposed');

    // Ensure the push manager is ready, as we might need it for the UI.
    await _ensurePushNotificationManagerInitialized();

    // The gateway expects the metadata to be under a 'metadata' key.
    final metadataJson = payload['metadata'];
    if (metadataJson == null) {
      debugPrint(
          'TelnyxVoipClient: No metadata in push payload, cannot process.');
      return;
    }

    final Map<String, dynamic> metadataMap;
    if (metadataJson is String) {
      metadataMap = jsonDecode(metadataJson);
    } else if (metadataJson is Map<String, dynamic>) {
      metadataMap = metadataJson;
    } else {
      debugPrint('TelnyxVoipClient: Invalid metadata format in push payload.');
      return;
    }

    final pushMetaData = PushMetaData.fromJson(metadataMap);

    // Check if this push has already been actioned (accepted or declined).
    final bool isActioned =
        (pushMetaData.isAnswer ?? false) || (pushMetaData.isDecline ?? false);

    if (isActioned) {
      // This is an app launch from an accepted/declined push.
      // Bypass the UI display and go straight to connection handling.
      debugPrint(
          'TelnyxVoipClient: Handling actioned push. Bypassing UI display.');

      // We need to get the stored config to connect.
      final config = await ConfigHelper.getConfig();
      if (config == null) {
        debugPrint(
            'TelnyxVoipClient: No stored config found for push handling. Aborting.');
        return;
      }
      // Update the in-memory config to ensure the session manager uses it.
      _storedConfig = config;

      // This will call the low-level telnyx_webrtc client to connect with the correct state.
      _sessionManager.handlePushNotificationWithConfig(pushMetaData, config);
    } else {
      // This is an initial push notification from a background isolate.
      // Display the native incoming call UI via the gateway.
      debugPrint('TelnyxVoipClient: Handling initial push. Displaying UI.');
      await _pushNotificationManager!.handlePushNotification(payload);
    }
  }

  /// Refreshes the current push token.
  ///
  /// Returns the new token if successful, null otherwise.
  Future<String?> refreshPushToken() async {
    if (_disposed) throw StateError('TelnyxVoipClient has been disposed');

    await _ensurePushNotificationManagerInitialized();
    return await _pushNotificationManager!.refreshToken();
  }

  /// Initializes the internal components.
  void _initializeComponents() {
    // Initialize session manager
    _sessionManager = SessionManager();

    // VSUP-364: Listen for iOS cellular-to-cellular radio transitions
    // (e.g. 5G SA → NSA). The native NetworkMonitor pushes these via the
    // `telnyx_common/network_monitor` method channel; on receipt we
    // force a disconnect + reconnect so the underlying telnyx_webrtc
    // SDK does not have to wait through its passive three-second
    // `_signalingHealthyWindow` before recovering. We start the monitor
    // asynchronously so construction never blocks on a slow platform
    // round-trip; failures are logged inside NetworkMonitor.start.
    _networkMonitor = NetworkMonitor(
      onCellularToCellularTransition: _forceReconnect,
    );
    unawaited(_networkMonitor!.start());

    // Create CallKit manager if native UI is enabled (but don't initialize yet)
    if (_pushConfig.enableNativeUI) {
      _callKitManager = CallKitManager(enableNativeUI: true);
    }

    // Initialize call state controller with CallKit manager
    _callStateController = CallStateController(
      _sessionManager.telnyxClient,
      _sessionManager,
      callKitManager: _callKitManager,
    );

    // Set up callbacks for waiting for invite logic
    _callStateController.setWaitingForInviteCallbacks(
      isWaitingForInvite: () => _waitingForInvite,
      onInviteAutoAccepted: () {
        debugPrint(
            'TelnyxVoipClient: Invite auto-accepted from terminated state, resetting waiting flag');
        _waitingForInvite = false;
      },
    );

    // Now initialize CallKit manager with callbacks that can access _callStateController
    if (_callKitManager != null) {
      _callKitManager!.initialize(
        onCallAccepted: (callId) {
          // [PUSH-DIAG] Log CallKit acceptance event
          debugPrint(
              '[PUSH-DIAG] VoipClient: CallKit onCallAccepted fired for $callId');
          debugPrint(
              '[PUSH-DIAG] VoipClient: Current calls count=${currentCalls.length}');

          // [PUSH-DIAG] Check if push data exists in SharedPreferences
          TelnyxClient.getPushData().then((storedData) {
            debugPrint(
                '[PUSH-DIAG] VoipClient: Checking SharedPreferences for existing push data...');
            debugPrint(
                '[PUSH-DIAG] VoipClient: StoredPushData exists=${storedData != null}');
            if (storedData != null) {
              debugPrint(
                  '[PUSH-DIAG] VoipClient: StoredPushData.keys=${storedData.keys.toList()}');
              debugPrint('[PUSH-DIAG] VoipClient: StoredPushData=$storedData');
            }
          });

          // Handle foreground call acceptance directly
          final call = _callStateController.currentCalls
              .where((c) => c.callId == callId)
              .firstOrNull;

          debugPrint(
              '[PUSH-DIAG] VoipClient: Found call with matching ID=${call != null}');
          if (call != null) {
            debugPrint(
                '[PUSH-DIAG] VoipClient: Call is incoming=${call.isIncoming}');
            debugPrint(
                '[PUSH-DIAG] VoipClient: Call state=${call.currentState}');
            debugPrint(
                '[PUSH-DIAG] VoipClient: Can answer=${call.currentState.canAnswer}');
          }
          debugPrint(
              '[PUSH-DIAG] VoipClient: Found answerable call=${call != null && call.isIncoming && call.currentState.canAnswer}');

          if (call != null && call.isIncoming && call.currentState.canAnswer) {
            debugPrint(
                'TelnyxVoipClient: Answering call $callId from foreground');
            call.answer();
          } else {
            debugPrint(
                'TelnyxVoipClient: Call $callId not found or not in answerable state');
          }
        },
        onCallDeclined: (callId) {
          debugPrint('TelnyxVoipClient: Call declined from CallKit - $callId');
          // Handle foreground call decline directly
          final call = _callStateController.currentCalls
              .where((c) => c.callId == callId)
              .firstOrNull;
          if (call != null && call.currentState.canHangup) {
            debugPrint(
                'TelnyxVoipClient: Declining call $callId from foreground');
            call.hangup();
          } else {
            debugPrint(
                'TelnyxVoipClient: Call $callId not found or not in declinable state');
          }
        },
        onCallEnded: (callId) {
          debugPrint('TelnyxVoipClient: Call ended from CallKit - $callId');
          // Update call state if needed
          final call = _callStateController.currentCalls
              .where((c) => c.callId == callId)
              .firstOrNull;
          if (call != null && !call.currentState.isTerminated) {
            call.hangup();
          }
        },
        // NEW: Add push notification callback for terminated state handling
        onPushNotificationAccepted: _handlePushNotificationAccepted,
      );
    }

    // Monitor connection state for call cleanup
    _callStateController
        .monitorConnectionState(_sessionManager.connectionState);
  }

  /// Ensures the push notification manager is initialized.
  Future<void> _ensurePushNotificationManagerInitialized() async {
    if (_pushNotificationManager != null) return;

    _pushNotificationManager = PushNotificationManager(config: _pushConfig);

    await _pushNotificationManager!.initialize(
      onPushNotificationProcessed: _handlePushNotificationProcessed,
      onPushNotificationAccepted: _handlePushNotificationAccepted,
      onPushNotificationDeclined: _handlePushNotificationDeclined,
      onTokenRefresh: _handleTokenRefresh,
      onForegroundCallAccepted: (callId) {
        debugPrint('TelnyxVoipClient: Foreground call accepted - $callId');
        // Handle foreground call acceptance
        final call = _callStateController.currentCalls
            .where((c) => c.callId == callId)
            .firstOrNull;
        if (call != null && call.isIncoming && call.currentState.canAnswer) {
          debugPrint('TelnyxVoipClient: Answering foreground call $callId');
          call.answer();
        } else {
          debugPrint(
              'TelnyxVoipClient: Foreground call $callId not found or not in answerable state');
        }
      },
      onForegroundCallDeclined: (callId) {
        debugPrint('TelnyxVoipClient: Foreground call declined - $callId');
        // Handle foreground call decline
        final call = _callStateController.currentCalls
            .where((c) => c.callId == callId)
            .firstOrNull;
        if (call != null && call.currentState.canHangup) {
          debugPrint('TelnyxVoipClient: Declining foreground call $callId');
          call.hangup();
        } else {
          debugPrint(
              'TelnyxVoipClient: Foreground call $callId not found or not in declinable state');
        }
      },
      onForegroundCallEnded: (callId) {
        debugPrint('TelnyxVoipClient: Foreground call ended - $callId');
        // Handle foreground call end
        final call = _callStateController.currentCalls
            .where((c) => c.callId == callId)
            .firstOrNull;
        if (call != null && !call.currentState.isTerminated) {
          debugPrint('TelnyxVoipClient: Ending foreground call $callId');
          call.hangup();
        }
      },
    );
  }

  /// Handles processed push notifications.
  void _handlePushNotificationProcessed(PushMetaData pushMetaData) {
    // Store the push metadata for potential use later
    _storedPushMetaData = pushMetaData;

    // Connect with push metadata to handle the incoming call
    _sessionManager.connectWithPushMetadata(pushMetaData);
  }

  /// Handles when a push notification is accepted via CallKit.
  ///
  /// This method follows the pattern from the old working implementation:
  /// 1. First check if there's an existing answerable incoming call
  /// 2. If yes, answer it directly (like old txClientViewModel.accept())
  /// 3. If no, fall back to push metadata processing for app launch
  void _handlePushNotificationAccepted(
      String callId, Map<String, dynamic> extra) async {
    // [PUSH-DIAG] Log push notification acceptance
    debugPrint(
        '[PUSH-DIAG] VoipClient: _handlePushNotificationAccepted CALLED');
    debugPrint('[PUSH-DIAG] VoipClient: callId=$callId');
    debugPrint('[PUSH-DIAG] VoipClient: extra.keys=${extra.keys.toList()}');
    debugPrint(
        '[PUSH-DIAG] VoipClient: Platform=${Platform.isIOS ? 'iOS' : 'Android'}');
    // Prevent duplicate processing if already connected and handling same push
    if (_sessionManager.telnyxClient.isConnected() &&
        _sessionManager.isHandlingPushNotification) {
      debugPrint(
          'VoipClient: SKIPPING - Already connected and handling push notification for call: $callId');
      return;
    }
    debugPrint(
        '[PUSH-DIAG] VoipClient: Current calls count=${currentCalls.length}');
    debugPrint(
        '[PUSH-DIAG] VoipClient: Current waiting for invite flag=$_waitingForInvite');

    debugPrint(
        'TelnyxVoipClient: ==================== PUSH NOTIFICATION ACCEPTED ====================');
    debugPrint('TelnyxVoipClient: Push notification accepted for call $callId');
    debugPrint(
        'TelnyxVoipClient: Platform: ${Platform.isIOS ? 'iOS' : 'Android'}');
    debugPrint('TelnyxVoipClient: Current calls count: ${currentCalls.length}');
    debugPrint(
        'TelnyxVoipClient: Current waiting for invite flag: $_waitingForInvite');

    try {
      if (Platform.isIOS) {
        // iOS-specific logic: Follow the old working implementation pattern
        // Step 1: Check if we have an existing answerable incoming call (like old implementation)
        final existingIncomingCall = currentCalls
            .where((call) => call.isIncoming && call.currentState.canAnswer)
            .firstOrNull;

        if (existingIncomingCall != null) {
          // Path A: We have an existing incoming call - answer it directly
          // This handles the case where the app is backgrounded or connection exists
          debugPrint(
              'TelnyxVoipClient: iOS - Found existing answerable incoming call ${existingIncomingCall.callId}. Answering directly.');
          await existingIncomingCall.answer();
          debugPrint(
              'TelnyxVoipClient: iOS - Successfully answered existing incoming call');
        } else {
          // Path B: No existing call - process as push notification with metadata
          // This handles the case where the app is terminated and needs to launch
          debugPrint(
              'TelnyxVoipClient: iOS - No existing answerable call found. Processing as push notification.');
          final metadata = _extractMetadata(extra);
          debugPrint(
              '[PUSH-DIAG] VoipClient: Metadata extracted=${metadata != null}');
          if (metadata != null) {
            debugPrint(
                '[PUSH-DIAG] VoipClient: Metadata keys=${metadata.keys.toList()}');
            debugPrint(
                'TelnyxVoipClient: iOS - Metadata present. Storing push data with acceptance flag. Metadata: $metadata');

            // Create the correct payload structure that TelnyxClient.setPushMetaData expects
            // The method expects metadata to be a JSON string, not a Map object
            final correctPayload = {
              'metadata':
                  jsonEncode(metadata), // Convert metadata Map to JSON string
            };

            TelnyxClient.setPushMetaData(
              correctPayload,
              isAnswer: true,
              isDecline: false,
            );

            // CRITICAL: Set waiting for invite flag for terminated state auto-acceptance
            // This matches the old working implementation pattern
            _waitingForInvite = true;
            debugPrint(
                'TelnyxVoipClient: iOS - Set waiting for invite flag to true for terminated state acceptance');

            // CRITICAL: Register the call with CallKitManager immediately for iOS
            // This prevents CallKit from timing out and ending the call
            if (Platform.isIOS && _callKitManager != null) {
              final normalizedCallId =
                  metadata['call_id']?.toString().toLowerCase() ??
                      callId.toLowerCase();
              debugPrint(
                  'TelnyxVoipClient: iOS - Pre-registering accepted call $normalizedCallId with CallKitManager');
              // Use setCallConnected which now also registers the call
              await _callKitManager!.setCallConnected(normalizedCallId);
            }

            debugPrint(
                'TelnyxVoipClient: iOS - Updated stored push data with acceptance flag');
            debugPrint(
                'TelnyxVoipClient: iOS - Stored payload keys: ${correctPayload.keys.toList()}');
            debugPrint(
                'TelnyxVoipClient: iOS - Stored metadata type: ${correctPayload['metadata'].runtimeType}');

            // CRITICAL: Automatically connect using stored config for terminated state
            // This is the missing piece that makes locked screen calls work
            debugPrint(
                'TelnyxVoipClient: iOS - Attempting automatic connection for terminated state...');
            final config = await ConfigHelper.getConfig();
            if (config != null) {
              debugPrint(
                  'TelnyxVoipClient: iOS - Found stored config, initiating connection...');
              _storedConfig = config;

              // Create push metadata from the extracted metadata
              final pushMetaData = PushMetaData.fromJson(metadata);
              pushMetaData.isAnswer = true;

              // Connect with push metadata to handle the incoming call
              _sessionManager.handlePushNotificationWithConfig(
                  pushMetaData, config);
              debugPrint(
                  'TelnyxVoipClient: iOS - Connection initiated with push metadata');
            } else {
              debugPrint(
                  'TelnyxVoipClient: iOS - WARNING: No stored config found for automatic connection!');
            }
          } else {
            debugPrint(
                'TelnyxVoipClient: iOS - WARNING: No metadata found, cannot process push notification!');
            // Attempt fallback: try to answer any existing call as last resort
            final anyIncomingCall =
                currentCalls.where((call) => call.isIncoming).firstOrNull;
            if (anyIncomingCall != null) {
              debugPrint(
                  'TelnyxVoipClient: iOS - Fallback: attempting to answer any incoming call ${anyIncomingCall.callId}');
              await anyIncomingCall.answer();
            }
          }
        }
      } else {
        // Android logic: Keep the existing approach that works
        // On Android, the extra structure should already be compatible with setPushMetaData
        TelnyxClient.setPushMetaData(
          extra,
          isAnswer: true,
          isDecline: false,
        );

        debugPrint(
            'TelnyxVoipClient: Android - Updated stored push data with acceptance flag (unchanged)');
      }
    } catch (e) {
      debugPrint(
          'TelnyxVoipClient: Error processing push notification acceptance: $e');
    }

    debugPrint('TelnyxVoipClient: Push notification acceptance processed');
    debugPrint(
        'TelnyxVoipClient: Final waiting for invite flag: $_waitingForInvite');
    debugPrint(
        'TelnyxVoipClient: ==================== PUSH ACCEPTANCE COMPLETE ====================');
  }

  /// Handles when a push notification is declined via CallKit.
  void _handlePushNotificationDeclined(
      String callId, Map<String, dynamic> extra) async {
    debugPrint('TelnyxVoipClient: Push notification declined for call $callId');

    final metadata = _extractMetadata(extra);
    if (metadata != null) {
      try {
        final PushMetaData pushMetaData = PushMetaData.fromJson(metadata)
          ..isDecline = true;
        final config = await ConfigHelper.getConfig();

        debugPrint(
            'TelnyxVoipClient: Handling push notification decline via background client.');

        if (config != null) {
          // The SessionManager holds the TelnyxClient instance.
          // We use it to send the decline message.
          _sessionManager.handlePushNotificationWithConfig(
              pushMetaData, config);
        } else {
          debugPrint(
              'TelnyxVoipClient: Could not get config for temp client to decline push');
        }
      } catch (e) {
        debugPrint(
            'TelnyxVoipClient: Error processing push notification decline: $e');
      } finally {
        // Only dispose if this is a background client (created for terminated state)
        // Main app clients should persist for future calls
        if (_isBackgroundClient) {
          debugPrint(
              'TelnyxVoipClient: Disposing background client after decline action.');
          dispose();
        } else {
          debugPrint(
              'TelnyxVoipClient: Keeping main app client alive after decline action.');
        }
      }
    }
  }

  /// Extracts metadata from CallKit extra data.
  Map<String, dynamic>? _extractMetadata(Map<String, dynamic> extra) {
    try {
      // First, try to get metadata from the standard location
      var metadata = extra['metadata'];

      // On iOS, the push notification payload includes an 'aps' wrapper
      // So if metadata is not found at extra['metadata'], check if it exists
      // at the root level alongside 'aps'
      if (metadata == null && extra.containsKey('aps')) {
        // This is likely an iOS push notification with aps wrapper
        // Look for metadata at the root level
        final extraKeys = extra.keys.where((key) => key != 'aps').toList();
        if (extraKeys.contains('metadata')) {
          metadata = extra['metadata'];
        }
      }

      if (metadata == null) return null;

      if (metadata is String) {
        return jsonDecode(metadata) as Map<String, dynamic>;
      } else if (metadata is Map<String, dynamic>) {
        return metadata;
      } else if (metadata is Map) {
        // Handle case where metadata is Map but not the exact type (common on iOS)
        return Map<String, dynamic>.from(metadata);
      }
      return null;
    } catch (e) {
      debugPrint('TelnyxVoipClient: Error extracting metadata: $e');
      return null;
    }
  }

  /// Returns whether the client has an established session.
  bool get _isSessionConnected => _sessionManager.currentState is Connected;

  /// Single decision point for which push token a login should register:
  /// a deferred refresh (received while a session was live) wins over the
  /// caller-provided token, which in turn wins over the live provider
  /// token. Consumes any pending deferred update.
  String? _resolvePushTokenForLogin(String? callerToken) =>
      resolvePushTokenForLogin(
        deferredToken: _pendingPushTokenUpdate,
        callerToken: callerToken,
        providerToken: currentPushToken,
      );

  /// Pure precedence rule shared by every login path; exposed for tests
  /// ([visibleForTesting]) so the rule itself is unit-testable without a
  /// live socket.
  @visibleForTesting
  static String? resolvePushTokenForLogin({
    required String? deferredToken,
    required String? callerToken,
    required String? providerToken,
  }) =>
      deferredToken ?? callerToken ?? providerToken;

  /// Handles push token refresh.
  ///
  /// This callback serves two scenarios:
  ///  1. The token arrives AFTER login (fresh install where getToken()
  ///     returned null during login) — re-login with the token so the
  ///     platform registers the device for push (VSUP-282).
  ///  2. The platform ROTATES the token (e.g. FCM onTokenRefresh after an
  ///     app restore or security event) — the rotated token must reach the
  ///     platform or inbound push silently stops working.
  /// When the callback fires with the same token that is already stored,
  /// the platform is already registered and nothing needs to be done.
  void _handleTokenRefresh(String newToken) {
    debugPrint(
        'TelnyxVoipClient: Push token refreshed: ${newToken.substring(0, 10)}...');

    // Skip ONLY when the stored token is already this exact token — a
    // non-null token from a previous session must NOT block registering a
    // rotated one.
    if (_storedConfig?.notificationToken == newToken) {
      debugPrint(
          'TelnyxVoipClient: Stored token unchanged, skipping re-registration');
      return;
    }

    if (_storedConfig == null) {
      debugPrint('TelnyxVoipClient: No stored config, nothing to re-register');
      return;
    }

    if (_isSessionConnected) {
      // The session is live; disconnecting mid-session would disrupt an
      // ongoing Verto call. Defer to the next explicit login instead.
      debugPrint(
          'TelnyxVoipClient: Session connected, deferring token update to next login');
      _pendingPushTokenUpdate = newToken;
      _deferredPushTokenController.add(newToken);
      return;
    }

    final storedConfig = _storedConfig!;
    if (storedConfig is CredentialConfig) {
      final newConfig = credentialConfigWithToken(storedConfig, newToken);
      debugPrint(
          'TelnyxVoipClient: Updating stored config with new push token and reconnecting');
      _storedConfig = newConfig;
      ConfigHelper.saveConfig(newConfig)
          .then((_) => _sessionManager.connectWithCredential(newConfig))
          .catchError((Object error) {
        debugPrint('TelnyxVoipClient: Token-refresh re-login failed: $error');
      });
    } else if (storedConfig is TokenConfig) {
      final newConfig = tokenConfigWithToken(storedConfig, newToken);
      debugPrint(
          'TelnyxVoipClient: Updating stored config with new push token and reconnecting');
      _storedConfig = newConfig;
      ConfigHelper.saveConfig(newConfig)
          .then((_) => _sessionManager.connectWithToken(newConfig))
          .catchError((Object error) {
        debugPrint('TelnyxVoipClient: Token-refresh re-login failed: $error');
      });
    } else {
      debugPrint(
          'TelnyxVoipClient: Unsupported stored config type ${storedConfig.runtimeType}, skipping token update');
    }
  }

  /// VSUP-364: Forces a disconnect + reconnect when the iOS native side
  /// reports a `.cellular` → `.cellular` transition (e.g. 5G SA → NSA
  /// handovers). Bypasses the underlying `telnyx_webrtc` SDK's passive
  /// three-second `_signalingHealthyWindow` (see
  /// `signaling_health_monitor.dart` in `telnyx_webrtc`) because that
  /// window waits for the socket to "self-heal" before intervening —
  /// and a radio handover never re-emits `ConnectivityResult.mobile`,
  /// so the SDK sees no change and the call drops.
  ///
  /// Uses the in-memory `_storedConfig` if available, otherwise falls
  /// back to the persisted config so the same code path covers a
  /// hot-session handover and a cold-launch-after-handover recovery.
  Future<void> _forceReconnect() async {
    if (_disposed) return;

    Config? config = _storedConfig;
    config ??= await ConfigHelper.getConfig();
    if (config == null) {
      debugPrint(
        'TelnyxVoipClient: forced reconnect skipped — no stored config.',
      );
      return;
    }

    debugPrint(
      'TelnyxVoipClient: forcing reconnect on cellular-to-cellular '
      'transition (VSUP-364).',
    );
    try {
      await _sessionManager.disconnect();
      if (config is CredentialConfig) {
        await _sessionManager.connectWithCredential(config);
      } else if (config is TokenConfig) {
        await _sessionManager.connectWithToken(config);
      } else {
        debugPrint(
          'TelnyxVoipClient: forced reconnect: unsupported config '
          'type ${config.runtimeType}.',
        );
      }
    } catch (e) {
      debugPrint('TelnyxVoipClient: forced reconnect failed: $e');
    }
  }

  /// Retrieves the current push token for the device.
  Future<String?> getiOSPushToken() async {
    var token;
    if (Platform.isIOS) {
      token = await FlutterCallkitIncoming.getDevicePushTokenVoIP();
    } else {
      debugPrint(
          'TelnyxVoipClient: getiOSPushToken called on non-iOS platform, returning null');
      return null;
    }
    return token;
  }

  /// Ends all active calls.
  Future<void> endAllCalls() async {
    if (_disposed) throw StateError('TelnyxVoipClient has been disposed');

    await _callKitManager?.endAllCalls();
  }

  /// Disposes of the client and cleans up all resources.
  ///
  /// This method should be called when the client is no longer needed
  /// to prevent memory leaks and ensure proper cleanup.
  void dispose() {
    if (_disposed) return;
    _disposed = true;

    _callStateController.dispose();
    _sessionManager.dispose();
    _pushNotificationManager?.dispose();
    _callKitManager?.dispose();
    _networkMonitor?.stop();
    _networkMonitor = null;
    _deferredPushTokenController.close();

    // Clear stored data
    _storedConfig = null;
    _storedPushMetaData = null;
    _storedPushPayload = null;
    _waitingForInvite = false;
    _pendingPushTokenUpdate = null;
  }
}
