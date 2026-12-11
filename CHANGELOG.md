## [0.3.0](https://github.com/team-telnyx/flutter-voice-commons/releases/tag/v0.3.0) (2026-12-11)

### Enhancement
- Bump `telnyx_webrtc` dependency from `^4.5.1` to `^4.6.0`, incorporating all improvements from SDK versions 4.5.2 and 4.6.0: per-call ICE / signaling recovery, the reconnect identity kept in secure storage with an expiry, and login secrets redacted from logs and call reports. The SDK now depends on `flutter_secure_storage`.
- Telnyx Common now identifies itself to the backend as `webrtc-flutter-commons` with its package version, on login and on reconnect and push flows.
- Added an optional `firebaseOptions` parameter to `TelnyxVoiceApp.handleBackgroundPush`. Pass `DefaultFirebaseOptions.currentPlatform` so the Android background isolate can initialize Firebase in release builds. Existing calls without it keep working.

### Bug Fixing
- Fixed most `CredentialConfig` / `TokenConfig` settings (for example `forceRelayCandidate`, `pushWhenActive`, `iceServers`, `pushAnswerTimeout` and call report options) being reset to their defaults when Telnyx Common logged in.
- Fixed `pushNotificationEnvironment` being reset to its default when Telnyx Common added the push token to the config.
- Fixed inbound calls not arriving after token login: the push token is now added to the config before login when the app did not set `notificationToken` itself. A token the app sets still takes precedence.
- Fixed a second outbound call placed right after a hangup sometimes connecting without outbound audio: late answer, ringing and bye messages are now matched to their own call and ignored once that call has ended.
- Fixed Firebase initialization in the Android background push isolate failing silently in release builds. It's now idempotent, and errors are logged and rethrown instead of swallowed.
- Fixed repeated CallKit initialization creating duplicate event listeners, which could deliver accept/decline events twice or through a stale callback.

## [0.2.0](https://github.com/team-telnyx/flutter-voice-commons/releases/tag/0.2.0) (2026-05-04)

### Enhancement
- Bump `telnyx_webrtc` dependency from `^4.1.0` to `^4.2.0`, incorporating all improvements from SDK version 4.2.0.
- Propagate `clientState` from the SDK's Call object through commons' `TelnyxVoipClient`, allowing consumers to observe the underlying client connection state.
- Upgrade `permission_handler` to `^12.0.1` with updated SDK constraints for compatibility.
- Add `permission_handler` macros to iOS Podfile template for proper permission declarations.
- Upgrade Kotlin to 2.1.0 and compileSdk to 36.
- Add OIDC publishing workflow for automated package publishing.
- Add `.pubignore` to exclude generated iOS files from published package.
- Resolve `dart pub publish` warnings.
- Gitignore `local.properties` and remove from tracking.

## [0.1.0](https://github.com/team-telnyx/flutter-voice-commons/releases/tag/0.1.0) (2026-03-08)

### Enhancement
- Bump `telnyx_webrtc` dependency from `^3.4.0` to `^4.1.0`, incorporating all improvements from SDK versions 3.4.1 through 4.1.0.
- Expose `callControlId` on the `Call` model, available when a call uses Telnyx Call Control. The ID is propagated from the SDK's Call object on answer.
- Automatic call quality reporting is now enabled by default (handled internally by the SDK — no opt-in required). Reports are posted to voice-sdk-proxy on call end.
- Improved TURN/STUN server configuration with UDP support for better connectivity.
- Missed call push notifications (introduced in SDK 4.0.0) are handled at the Dart layer by commons automatically.

### Breaking (iOS only)
- **iOS AppDelegate update required.** The SDK 4.0.0+ server now sends `"Missed call!"` VoIP push notifications when calls are cancelled or missed. Your iOS `AppDelegate.swift` must handle these before they reach CallKit, otherwise stale call UI will appear. See the updated example app's `AppDelegate.swift` for the required `"Missed call!"` check in `didReceiveIncomingPushWith`. Android requires no changes.

## [0.0.2-beta](https://github.com/team-telnyx/flutter-voice-commons/releases/tag/0.0.1-beta) (2025-10-21)

### Enhancement
- Bump telnyx_webrtc dependency to 3.1.0 to incorporate latest WebRTC improvements and bug fixes.
- Implement connection quality metric callback to monitor connection state in real-time. (Updates in 30 second intervals)
- Allow for fetching and applying of preferred codecs from telnyx_voip_client for new calls. 

## [0.0.1-beta](https://github.com/team-telnyx/flutter-voice-commons/releases/tag/0.0.1-beta) (2025-08-25)

### Enhancement
- Initial beta release of the Flutter Voice Commons SDK, providing foundational VoIP functionalities for Flutter applications.
- Features include:
  - SIP Credential Login
  - Connection State Monitoring
  - Outgoing Call Handling
  - Call State Display
  - Native UI Integration (CallKit for iOS, ConnectionService for Android)
  - Push Notification Handling for Background Calls on both platforms 