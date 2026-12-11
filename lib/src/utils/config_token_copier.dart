library;

import 'package:telnyx_webrtc/telnyx_webrtc.dart'
    show CredentialConfig, TokenConfig;

/// Copies a published telnyx_webrtc [Config] subclass with a new
/// notification token, preserving every other field.
///
/// telnyx_webrtc does not expose `copyWith` (as of 4.6.x), so fields are
/// copied explicitly here. This MUST be kept in lockstep with the SDK's
/// Config surface — when telnyx_webrtc adds a new field, add it below or
/// callers' settings are silently reset to constructor defaults.

/// Returns a copy of [config] with [token] as the notification token.
CredentialConfig credentialConfigWithToken(
        CredentialConfig config, String token) =>
    copyCredentialConfig(config, notificationToken: token);

/// Returns a copy of [config] with [token] as the notification token.
TokenConfig tokenConfigWithToken(TokenConfig config, String token) =>
    copyTokenConfig(config, notificationToken: token);

/// Returns a full copy of [config], replacing only the arguments given.
///
/// [mobileSdkName] and [mobileSdkVersion] must be given together, as the SDK
/// requires.
CredentialConfig copyCredentialConfig(
  CredentialConfig config, {
  String? notificationToken,
  String? mobileSdkName,
  String? mobileSdkVersion,
}) {
  return CredentialConfig(
    sipUser: config.sipUser,
    sipPassword: config.sipPassword,
    sipCallerIDName: config.sipCallerIDName,
    sipCallerIDNumber: config.sipCallerIDNumber,
    notificationToken: notificationToken ?? config.notificationToken,
    autoReconnect: config.autoReconnect,
    logLevel: config.logLevel,
    debug: config.debug,
    customLogger: config.customLogger,
    ringTonePath: config.ringTonePath,
    ringbackPath: config.ringbackPath,
    reconnectionTimeout: config.reconnectionTimeout,
    pushAnswerTimeout: config.pushAnswerTimeout,
    region: config.region,
    fallbackOnRegionFailure: config.fallbackOnRegionFailure,
    forceRelayCandidate: config.forceRelayCandidate,
    pushWhenActive: config.pushWhenActive,
    iceServers: config.iceServers,
    serverConfiguration: config.serverConfiguration,
    callReportInterval: config.callReportInterval,
    callReportLogLevel: config.callReportLogLevel,
    callReportMaxLogEntries: config.callReportMaxLogEntries,
    enableCallReports: config.enableCallReports,
    debugOutput: config.debugOutput,
    debugLogLevel: config.debugLogLevel,
    debugLogMaxEntries: config.debugLogMaxEntries,
    callReportFlushInterval: config.callReportFlushInterval,
    prefetchIceCandidates: config.prefetchIceCandidates,
    autoRecoverCalls: config.autoRecoverCalls,
    hangupOnBeforeUnload: config.hangupOnBeforeUnload,
    maxReconnectAttempts: config.maxReconnectAttempts,
    enableStructuredErrors: config.enableStructuredErrors,
    enableSignalingHealthMonitor: config.enableSignalingHealthMonitor,
    mediaPermissionsRecovery: config.mediaPermissionsRecovery,
    pushNotificationEnvironment: config.pushNotificationEnvironment,
    mobileSdkName: mobileSdkName ?? config.mobileSdkName,
    mobileSdkVersion: mobileSdkVersion ?? config.mobileSdkVersion,
  );
}

/// Returns a full copy of [config], replacing only the arguments given.
///
/// [mobileSdkName] and [mobileSdkVersion] must be given together, as the SDK
/// requires.
TokenConfig copyTokenConfig(
  TokenConfig config, {
  String? notificationToken,
  String? mobileSdkName,
  String? mobileSdkVersion,
}) {
  return TokenConfig(
    sipToken: config.sipToken,
    sipCallerIDName: config.sipCallerIDName,
    sipCallerIDNumber: config.sipCallerIDNumber,
    notificationToken: notificationToken ?? config.notificationToken,
    autoReconnect: config.autoReconnect,
    logLevel: config.logLevel,
    debug: config.debug,
    customLogger: config.customLogger,
    ringTonePath: config.ringTonePath,
    ringbackPath: config.ringbackPath,
    reconnectionTimeout: config.reconnectionTimeout,
    pushAnswerTimeout: config.pushAnswerTimeout,
    region: config.region,
    fallbackOnRegionFailure: config.fallbackOnRegionFailure,
    forceRelayCandidate: config.forceRelayCandidate,
    pushWhenActive: config.pushWhenActive,
    iceServers: config.iceServers,
    serverConfiguration: config.serverConfiguration,
    callReportInterval: config.callReportInterval,
    callReportLogLevel: config.callReportLogLevel,
    callReportMaxLogEntries: config.callReportMaxLogEntries,
    enableCallReports: config.enableCallReports,
    debugOutput: config.debugOutput,
    debugLogLevel: config.debugLogLevel,
    debugLogMaxEntries: config.debugLogMaxEntries,
    callReportFlushInterval: config.callReportFlushInterval,
    prefetchIceCandidates: config.prefetchIceCandidates,
    autoRecoverCalls: config.autoRecoverCalls,
    hangupOnBeforeUnload: config.hangupOnBeforeUnload,
    maxReconnectAttempts: config.maxReconnectAttempts,
    enableStructuredErrors: config.enableStructuredErrors,
    enableSignalingHealthMonitor: config.enableSignalingHealthMonitor,
    mediaPermissionsRecovery: config.mediaPermissionsRecovery,
    pushNotificationEnvironment: config.pushNotificationEnvironment,
    mobileSdkName: mobileSdkName ?? config.mobileSdkName,
    mobileSdkVersion: mobileSdkVersion ?? config.mobileSdkVersion,
  );
}
