import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:telnyx_common/src/utils/config_helper.dart';
import 'package:telnyx_webrtc/config/telnyx_config.dart';
import 'package:telnyx_webrtc/model/region.dart';
import 'package:telnyx_webrtc/utils/logging/log_level.dart';

/// The reconnect identity is owned by telnyx_webrtc, but Commons is the layer
/// that knows the caller's pinned region. These keys mirror
/// `ReconnectTokenStore` so the reproduction compiles against the base commit.
const _reconnectTokenKey = 'telnyx-voice-sdk-id';
const _reconnectSessionIdKey = 'telnyx-voice-sdk-session-id';
const _reconnectSessionStoredAtKey = 'telnyx-voice-sdk-session-id-stored-at';
const _reconnectRegionKey = 'telnyx-voice-sdk-region';

CredentialConfig _credentialConfig(Region region) => CredentialConfig(
      sipUser: 'user',
      sipPassword: 'password',
      sipCallerIDName: 'Caller',
      sipCallerIDNumber: '1001',
      logLevel: LogLevel.none,
      debug: false,
      region: region,
    );

TokenConfig _tokenConfig(Region region) => TokenConfig(
      sipToken: 'token',
      sipCallerIDName: 'Caller',
      sipCallerIDNumber: '1001',
      logLevel: LogLevel.none,
      debug: false,
      region: region,
    );

Map<String, Object> _storedIdentity(Region region) => {
      _reconnectTokenKey: 'stale-voice-sdk-id',
      _reconnectSessionIdKey: 'stale-session-id',
      _reconnectSessionStoredAtKey: 1234,
      _reconnectRegionKey: region.value,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ConfigHelper keeps the pinned region', () {
    test('credential config restores the region it was saved with', () async {
      await ConfigHelper.saveConfig(_credentialConfig(Region.eu));

      final restored = await ConfigHelper.getConfig();

      expect(restored, isA<CredentialConfig>());
      expect(restored!.region, Region.eu);
    });

    test('token config restores the region it was saved with', () async {
      await ConfigHelper.saveConfig(_tokenConfig(Region.apac));

      final restored = await ConfigHelper.getConfig();

      expect(restored, isA<TokenConfig>());
      expect(restored!.region, Region.apac);
    });

    test('falls back to the core reconnect region for pre-upgrade installs',
        () async {
      SharedPreferences.setMockInitialValues({
        'token': 'token',
        'sipName': 'Caller',
        'sipNumber': '1001',
        ..._storedIdentity(Region.usWest),
      });

      final restored = await ConfigHelper.getConfig();

      expect(restored, isA<TokenConfig>());
      expect(restored!.region, Region.usWest);
    });
  });

  group('pinned-region changes drop the stored reconnect identity', () {
    test(
        'credential login in a different region clears voice_sdk_id and session',
        () async {
      SharedPreferences.setMockInitialValues({
        'sipUser': 'user',
        'sipPassword': 'password',
        'sipName': 'Caller',
        'sipNumber': '1001',
        'region': Region.usEast.value,
        ..._storedIdentity(Region.usEast),
      });

      await ConfigHelper.saveConfig(_credentialConfig(Region.eu));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_reconnectTokenKey), isNull);
      expect(prefs.getString(_reconnectSessionIdKey), isNull);
      expect(prefs.getInt(_reconnectSessionStoredAtKey), isNull);
      expect(prefs.getString(_reconnectRegionKey), isNull);
    });

    test('token login detects a change from the core reconnect region',
        () async {
      // Older installs may only have the core SDK's reconnect region key.
      SharedPreferences.setMockInitialValues({
        'token': 'token',
        'sipName': 'Caller',
        'sipNumber': '1001',
        ..._storedIdentity(Region.usCentral),
      });

      await ConfigHelper.saveConfig(_tokenConfig(Region.eu));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_reconnectTokenKey), isNull);
      expect(prefs.getString(_reconnectSessionIdKey), isNull);
      expect(prefs.getString(_reconnectRegionKey), isNull);
    });

    test('an unknown legacy region with a stored identity is dropped',
        () async {
      SharedPreferences.setMockInitialValues({
        'sipUser': 'user',
        'sipPassword': 'password',
        'sipName': 'Caller',
        'sipNumber': '1001',
        _reconnectTokenKey: 'legacy-voice-sdk-id',
      });

      await ConfigHelper.saveConfig(_credentialConfig(Region.eu));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_reconnectTokenKey), isNull);
    });
  });

  group('same-region logins preserve reconnect', () {
    test('app relaunch keeps the identity when the stored region is restored',
        () async {
      SharedPreferences.setMockInitialValues({
        'sipUser': 'user',
        'sipPassword': 'password',
        'sipName': 'Caller',
        'sipNumber': '1001',
        'region': Region.usWest.value,
        ..._storedIdentity(Region.usWest),
      });

      // loginFromStoredConfig reads the config and then logs in again.
      final restored = await ConfigHelper.getConfig();
      expect(restored!.region, Region.usWest);

      await ConfigHelper.saveConfig(restored);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_reconnectTokenKey), 'stale-voice-sdk-id');
      expect(prefs.getString(_reconnectSessionIdKey), 'stale-session-id');
      expect(prefs.getString(_reconnectRegionKey), Region.usWest.value);
    });

    test('credential login keeps a voice_sdk_id pinned to the same region',
        () async {
      SharedPreferences.setMockInitialValues({
        'sipUser': 'user',
        'sipPassword': 'password',
        'sipName': 'Caller',
        'sipNumber': '1001',
        'region': Region.usEast.value,
        ..._storedIdentity(Region.usEast),
      });

      await ConfigHelper.saveConfig(_credentialConfig(Region.usEast));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_reconnectTokenKey), 'stale-voice-sdk-id');
      expect(prefs.getString(_reconnectSessionIdKey), 'stale-session-id');
      expect(prefs.getInt(_reconnectSessionStoredAtKey), 1234);
      expect(prefs.getString(_reconnectRegionKey), Region.usEast.value);
    });

    test('token login keeps a voice_sdk_id pinned to the same region',
        () async {
      SharedPreferences.setMockInitialValues({
        'token': 'token',
        'sipName': 'Caller',
        'sipNumber': '1001',
        'region': Region.caCentral.value,
        ..._storedIdentity(Region.caCentral),
      });

      await ConfigHelper.saveConfig(_tokenConfig(Region.caCentral));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_reconnectTokenKey), 'stale-voice-sdk-id');
      expect(prefs.getString(_reconnectRegionKey), Region.caCentral.value);
    });
  });
}
