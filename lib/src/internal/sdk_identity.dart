import 'package:telnyx_common/src/utils/config_token_copier.dart';
import 'package:telnyx_webrtc/config/telnyx_config.dart';

/// The single source of truth for the SDK identity emitted by telnyx_common.
///
/// This file is the only place in the Commons package where `webrtc-flutter-commons`
/// identity literals live. Other call sites (e.g. [ConfigHelper]) MUST import
/// these constants instead of repeating the literals, so the wire payload,
/// the cached stored config, and the in-memory reconnect config all agree.
///
const String commonsSdkName = 'webrtc-flutter-commons';
const String commonsSdkVersion = '0.3.0';

CredentialConfig withCommonsCredentialIdentity(CredentialConfig config) =>
    copyCredentialConfig(
      config,
      mobileSdkName: commonsSdkName,
      mobileSdkVersion: commonsSdkVersion,
    );

TokenConfig withCommonsTokenIdentity(TokenConfig config) => copyTokenConfig(
      config,
      mobileSdkName: commonsSdkName,
      mobileSdkVersion: commonsSdkVersion,
    );
