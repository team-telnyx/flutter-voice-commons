import 'package:shared_preferences/shared_preferences.dart';
import 'package:telnyx_webrtc/config/telnyx_config.dart';
import 'package:telnyx_webrtc/model/region.dart';
import 'package:telnyx_webrtc/utils/logging/log_level.dart';
import 'package:telnyx_common/src/internal/sdk_identity.dart';

/// A helper class to manage loading and saving of Telnyx configuration
/// from the device's persistent storage.
class ConfigHelper {
  static const _sipUserKey = 'sipUser';
  static const _sipPasswordKey = 'sipPassword';
  static const _tokenKey = 'token';
  static const _sipNameKey = 'sipName';
  static const _sipNumberKey = 'sipNumber';
  static const _notificationTokenKey = 'notificationToken';
  static const _forceRelayCandidateKey = 'forceRelayCandidate';
  static const _reconnectionTimeoutKey = 'reconnectionTimeout';
  static const _logLevelKey = 'logLevel';
  static const _debugKey = 'debug';
  static const _regionKey = 'region';

  // Reconnect identity keys owned by telnyx_webrtc's ReconnectTokenStore.
  // They are mirrored here (rather than imported) so Commons can drop a stale
  // identity even when the resolved core SDK predates its connect-time region
  // check.
  static const _reconnectTokenKey = 'telnyx-voice-sdk-id';
  static const _reconnectSessionIdKey = 'telnyx-voice-sdk-session-id';
  static const _reconnectSessionStoredAtKey =
      'telnyx-voice-sdk-session-id-stored-at';
  static const _reconnectRegionKey = 'telnyx-voice-sdk-region';

  /// Saves the provided [config] to SharedPreferences.
  ///
  /// This method automatically handles whether the config is a
  /// [CredentialConfig] or a [TokenConfig].
  static Future<void> saveConfig(Config config) async {
    final prefs = await SharedPreferences.getInstance();

    // Capture the previously pinned region before clearing the stored config.
    // The core SDK records the region its reconnect identity belongs to, so it
    // is a safe fallback for installs that predate region persistence here.
    final previousCommonsRegion = prefs.getString(_regionKey);
    final previousReconnectRegion = prefs.getString(_reconnectRegionKey);
    final previousRegion = previousCommonsRegion ?? previousReconnectRegion;
    final hasStoredReconnectIdentity =
        prefs.getString(_reconnectTokenKey) != null ||
            prefs.getString(_reconnectSessionIdKey) != null;

    await _clearConfig(); // Clear old config first

    if (config is TokenConfig) {
      await prefs.setString(_tokenKey, config.sipToken);
    } else if (config is CredentialConfig) {
      await prefs.setString(_sipUserKey, config.sipUser);
      await prefs.setString(_sipPasswordKey, config.sipPassword);
    }

    await prefs.setString(_sipNameKey, config.sipCallerIDName);
    await prefs.setString(_sipNumberKey, config.sipCallerIDNumber);
    //await prefs.setBool(_forceRelayCandidateKey, config.forceRelayCandidate);
    if (config.reconnectionTimeout != null) {
      await prefs.setInt(_reconnectionTimeoutKey, config.reconnectionTimeout!);
    }
    if (config.notificationToken != null) {
      await prefs.setString(_notificationTokenKey, config.notificationToken!);
    }

    // Save LogLevel and debug flag
    await prefs.setInt(_logLevelKey, config.logLevel.index);
    await prefs.setBool(_debugKey, config.debug);
    // Persist the pinned region so a later loginFromStoredConfig reconnects
    // to the same gateway instead of silently falling back to Region.auto.
    await prefs.setString(_regionKey, config.region.value);

    // A reconnect identity is only valid for the region it was issued in.
    // Keeping it across a pinned-region change makes the next connection
    // re-anchor on the old region's gateway regardless of the new config.
    final regionChanged =
        previousRegion != null && previousRegion != config.region.value;
    final legacyIdentityWithoutRegion =
        previousRegion == null && hasStoredReconnectIdentity;
    if (regionChanged || legacyIdentityWithoutRegion) {
      await _clearReconnectIdentity(prefs);
      print(
        'ConfigHelper: Pinned region changed/unknown '
        '($previousRegion -> ${config.region.value}); '
        'dropped stored reconnect identity.',
      );
    }

    print('ConfigHelper: Configuration saved successfully.');
  }

  /// Retrieves a [Config] object from SharedPreferences.
  ///
  /// It automatically determines whether to create a [CredentialConfig] or a
  /// [TokenConfig] based on the stored data. If no configuration is found,
  /// it returns null.
  static Future<Config?> getConfig() async {
    final prefs = await SharedPreferences.getInstance();

    final sipUser = prefs.getString(_sipUserKey);
    final sipPassword = prefs.getString(_sipPasswordKey);
    final token = prefs.getString(_tokenKey);
    final sipName = prefs.getString(_sipNameKey);
    final sipNumber = prefs.getString(_sipNumberKey);
    final notificationToken = prefs.getString(_notificationTokenKey);
    // ignore: unused_local_variable
    final forceRelayCandidate = prefs.getBool(_forceRelayCandidateKey) ?? false;
    final reconnectionTimeout = prefs.getInt(_reconnectionTimeoutKey);

    // Retrieve saved LogLevel and debug values
    final logLevelIndex = prefs.getInt(_logLevelKey) ?? LogLevel.all.index;
    final logLevel = LogLevel.values[logLevelIndex];
    final debug = prefs.getBool(_debugKey) ?? false;
    // Fall back to the region the core SDK pinned the last reconnect identity
    // under. Installs upgraded from versions that did not persist the region
    // here still restore the caller's region instead of silently using auto.
    final region = Region.fromValue(prefs.getString(_regionKey) ?? '') ??
        Region.fromValue(prefs.getString(_reconnectRegionKey) ?? '') ??
        Region.auto;

    if (sipName == null || sipNumber == null) {
      print('ConfigHelper: No stored configuration found.');
      return null;
    }

    if (token != null) {
      print('ConfigHelper: Found stored TokenConfig.');
      return TokenConfig(
        sipToken: token,
        sipCallerIDName: sipName,
        sipCallerIDNumber: sipNumber,
        notificationToken: notificationToken,
        logLevel: logLevel,
        debug: debug,
        //forceRelayCandidate: forceRelayCandidate,
        reconnectionTimeout: reconnectionTimeout,
        region: region,
        mobileSdkName: commonsSdkName,
        mobileSdkVersion: commonsSdkVersion,
      );
    } else if (sipUser != null && sipPassword != null) {
      print('ConfigHelper: Found stored CredentialConfig.');
      return CredentialConfig(
        sipUser: sipUser,
        sipPassword: sipPassword,
        sipCallerIDName: sipName,
        sipCallerIDNumber: sipNumber,
        notificationToken: notificationToken,
        logLevel: logLevel,
        debug: debug,
        //forceRelayCandidate: forceRelayCandidate,
        reconnectionTimeout: reconnectionTimeout,
        region: region,
        mobileSdkName: commonsSdkName,
        mobileSdkVersion: commonsSdkVersion,
      );
    }

    print('ConfigHelper: Stored configuration is incomplete.');
    return null;
  }

  /// Clears any stored Telnyx configuration from SharedPreferences.
  static Future<void> _clearConfig() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sipUserKey);
    await prefs.remove(_sipPasswordKey);
    await prefs.remove(_tokenKey);
    await prefs.remove(_sipNameKey);
    await prefs.remove(_sipNumberKey);
    await prefs.remove(_notificationTokenKey);
    await prefs.remove(_forceRelayCandidateKey);
    await prefs.remove(_reconnectionTimeoutKey);
    await prefs.remove(_logLevelKey);
    await prefs.remove(_debugKey);
    await prefs.remove(_regionKey);
    print('ConfigHelper: Cleared stored configuration.');
  }

  /// Drops the persisted reconnect identity and its pinned-region marker.
  ///
  /// Mirrors the core SDK's `ReconnectTokenStore.clearReconnectIdentity()`
  /// (leaving the active-calls recovery marker untouched) so this works with
  /// older `telnyx_webrtc` versions that do not compare regions on connect.
  static Future<void> _clearReconnectIdentity(SharedPreferences prefs) async {
    await prefs.remove(_reconnectTokenKey);
    await prefs.remove(_reconnectSessionIdKey);
    await prefs.remove(_reconnectSessionStoredAtKey);
    await prefs.remove(_reconnectRegionKey);
  }
}
