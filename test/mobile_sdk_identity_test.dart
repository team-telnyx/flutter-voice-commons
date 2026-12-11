import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:telnyx_common/src/utils/config_helper.dart';
import 'package:telnyx_common/src/internal/sdk_identity.dart';
import 'package:telnyx_webrtc/config/telnyx_config.dart';
import 'package:telnyx_webrtc/model/region.dart';
import 'package:telnyx_webrtc/model/tx_ice_server.dart';
import 'package:telnyx_webrtc/utils/logging/log_level.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('credential and token connection configs carry Commons identity', () {
    final credential = withCommonsCredentialIdentity(CredentialConfig(
      sipUser: 'user',
      sipPassword: 'password',
      sipCallerIDName: 'Caller',
      sipCallerIDNumber: '1001',
      logLevel: LogLevel.none,
      debug: false,
    ));
    final token = withCommonsTokenIdentity(TokenConfig(
      sipToken: 'token',
      sipCallerIDName: 'Caller',
      sipCallerIDNumber: '1001',
      logLevel: LogLevel.none,
      debug: false,
    ));

    for (final config in [credential, token]) {
      expect(config.effectiveSdkName, commonsSdkName);
      expect(config.effectiveSdkVersion, commonsSdkVersion);
    }
  });

  test('stored credential config restores Flutter Commons identity', () async {
    await ConfigHelper.saveConfig(CredentialConfig(
      sipUser: 'user',
      sipPassword: 'password',
      sipCallerIDName: 'Caller',
      sipCallerIDNumber: '1001',
      logLevel: LogLevel.none,
      debug: false,
    ));

    final config = await ConfigHelper.getConfig() as CredentialConfig;
    expect(config.effectiveSdkName, commonsSdkName);
    expect(config.effectiveSdkVersion, commonsSdkVersion);
  });

  test('stored token config restores Flutter Commons identity', () async {
    await ConfigHelper.saveConfig(TokenConfig(
      sipToken: 'token',
      sipCallerIDName: 'Caller',
      sipCallerIDNumber: '1001',
      logLevel: LogLevel.none,
      debug: false,
    ));

    final config = await ConfigHelper.getConfig() as TokenConfig;
    expect(config.effectiveSdkName, commonsSdkName);
    expect(config.effectiveSdkVersion, commonsSdkVersion);
  });

  test('commonsSdkVersion matches the pubspec version', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version =
        RegExp(r'^version:\s*(\S+)', multiLine: true).firstMatch(pubspec)!;
    expect(commonsSdkVersion, version.group(1));
  });

  test('identity helpers keep every other config setting', () {
    final credential = withCommonsCredentialIdentity(CredentialConfig(
      sipUser: 'user',
      sipPassword: 'password',
      sipCallerIDName: 'Caller',
      sipCallerIDNumber: '1001',
      notificationToken: 'push-token',
      logLevel: LogLevel.none,
      debug: false,
      pushAnswerTimeout: 77,
      region: Region.usCentral,
      forceRelayCandidate: true,
      pushWhenActive: true,
      iceServers: [
        TxIceServer(urls: ['stun:stun.example.com'])
      ],
      enableCallReports: false,
      enableSignalingHealthMonitor: false,
      maxReconnectAttempts: 3,
      pushNotificationEnvironment: 'development',
    ));

    expect(credential.effectiveSdkName, commonsSdkName);
    expect(credential.effectiveSdkVersion, commonsSdkVersion);
    expect(credential.notificationToken, 'push-token');
    expect(credential.pushAnswerTimeout, 77);
    expect(credential.region, Region.usCentral);
    expect(credential.forceRelayCandidate, true);
    expect(credential.pushWhenActive, true);
    expect(credential.iceServers!.single.urls, ['stun:stun.example.com']);
    expect(credential.enableCallReports, false);
    expect(credential.enableSignalingHealthMonitor, false);
    expect(credential.maxReconnectAttempts, 3);
    expect(credential.pushNotificationEnvironment, 'development');

    final token = withCommonsTokenIdentity(TokenConfig(
      sipToken: 'token',
      sipCallerIDName: 'Caller',
      sipCallerIDNumber: '1001',
      logLevel: LogLevel.none,
      debug: false,
      forceRelayCandidate: true,
      pushWhenActive: true,
      pushNotificationEnvironment: 'production',
    ));

    expect(token.effectiveSdkName, commonsSdkName);
    expect(token.sipToken, 'token');
    expect(token.forceRelayCandidate, true);
    expect(token.pushWhenActive, true);
    expect(token.pushNotificationEnvironment, 'production');
  });
}
