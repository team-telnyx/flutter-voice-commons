// VSUP-364 — iOS-side detector for cellular-to-cellular radio
// transitions (e.g. 5G SA → NSA handovers).
//
// `Connectivity().onConnectivityChanged` (the only connectivity source
// wired into `telnyx_webrtc`) collapses every cellular radio into the
// single `ConnectivityResult.mobile` bucket, so the underlying SDK
// cannot tell when the radio flipped while the path stayed on the
// cellular interface. During such a transition the socket silently
// goes stale and the call drops; the SDK's `signaling_health_monitor`
// would normally wait through its passive three-second
// `_signalingHealthyWindow` before intervening.
//
// `TelnyxNetworkMonitor` is the iOS half of the bypass: it runs an
// `NWPathMonitor`, watches the radio-access technology on every
// cellular interface, and broadcasts a method-channel event to Flutter
// whenever the new radio is still cellular but the technology changed
// (5G SA → NSA, LTE → 5G NSA, etc.). Dart then forces a disconnect +
// reconnect on the active session.
//
// The Podfile deployment target is iOS 13.0, but the 5G NR radio-access
// technology values (`.nrSa`, `.nrNsa`) only exist on iOS 14+. We
// therefore annotate the helpers that touch those enum cases with
// `@available(iOS 14, *)` and call them from `#available`-guarded
// call sites only.

import Foundation
import Network
import Flutter

/// Telnyx-flutter-commons iOS network monitor.
///
/// Listens for `NWPath` updates via `NWPathMonitor` and emits a
/// `cellularToCellular` method-channel call to Flutter whenever the
/// radio-access technology on a cellular interface changes while the
/// path stays on the cellular interface.
final class TelnyxNetworkMonitor {

    /// Method-channel name. Must match `NetworkMonitor.channelName` in Dart.
    static let channelName = "telnyx_common/network_monitor"

    /// Method the Dart side invokes to tell the native side to start.
    static let startMethod = "start"

    /// Method the Dart side invokes to tell the native side to stop.
    static let stopMethod = "stop"

    /// Method the native side invokes on the channel to push a
    /// cellular-to-cellular transition event into Dart.
    static let cellularToCellularMethod = "cellularToCellular"

    private let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(
        label: "com.telnyx.networkmonitor",
        qos: .utility
    )

    private weak var channel: FlutterMethodChannel?

    /// Last cellular radio-access technology we observed, keyed by the
    /// `NWInterface.Index` of the cellular interface. `nil` means "no
    /// cellular path observed yet" — the first observed radio is the
    /// baseline, not a transition.
    ///
    /// `NWInterface.RadioAccessTechnology` exists on iOS 13+, so the
    /// dictionary type itself is fine on iOS 13; only specific values
    /// (`.nrSa`, `.nrNsa`) are iOS 14+. We never put iOS-14-only
    /// values into this dictionary on iOS 13.
    private var lastRadioByInterfaceIndex: [Int: NWInterface.RadioAccessTechnology] = [:]

    /// Set when the user (Dart) calls `start`. Cleared on `stop`. We
    /// keep the underlying `NWPathMonitor` running while `started` is
    /// `true` and tear it down otherwise so the host app does not pay
    /// for path monitoring while no `TelnyxVoipClient` is alive.
    private var started = false

    init(channel: FlutterMethodChannel) {
        self.channel = channel
        monitor.pathUpdateHandler = { [weak self] path in
            self?.handlePathUpdate(path)
        }
    }

    /// Tells the monitor to start publishing events. Idempotent.
    func start() {
        guard !started else { return }
        started = true
        lastRadioByInterfaceIndex.removeAll()
        monitor.start(queue: monitorQueue)
        NSLog("TelnyxNetworkMonitor: started")
    }

    /// Tells the monitor to stop publishing events. Idempotent.
    func stop() {
        guard started else { return }
        started = false
        monitor.cancel()
        lastRadioByInterfaceIndex.removeAll()
        NSLog("TelnyxNetworkMonitor: stopped")
    }

    // MARK: - Path handling

    /// Inspects the latest `NWPath`. If any cellular interface on the
    /// path has changed radio-access technology compared to the
    /// previous observation, broadcast a `cellularToCellular` event to
    /// the Dart side.
    private func handlePathUpdate(_ path: NWPath) {
        guard started else { return }
        // `NWInterface.radioAccessTechnology` is iOS 14+. Below that
        // we have nothing useful to compare, so we skip.
        guard #available(iOS 14.0, *) else { return }

        for interface in path.availableInterfaces
        where interface.type == .cellular {
            guard let radio = Self.radioAccessTechnology(for: interface) else {
                // We cannot read the radio on this iOS version /
                // interface; skip.
                continue
            }

            let key = Int(interface.index)
            if let previous = lastRadioByInterfaceIndex[key] {
                if previous != radio {
                    NSLog(
                        "TelnyxNetworkMonitor: cellular radio changed " +
                        "\(Self.radioLabel(previous)) → \(Self.radioLabel(radio))"
                    )
                    sendCellularToCellular(from: previous, to: radio)
                }
            }
            lastRadioByInterfaceIndex[key] = radio
        }
    }

    /// Pushes a `cellularToCellular` event into Dart. Falls back to
    /// `NSLog` if the channel has been torn down (e.g. the engine
    /// stopped between path updates).
    @available(iOS 14.0, *)
    private func sendCellularToCellular(
        from: NWInterface.RadioAccessTechnology,
        to: NWInterface.RadioAccessTechnology
    ) {
        guard let channel = channel else {
            NSLog("TelnyxNetworkMonitor: channel gone, dropping event")
            return
        }
        let payload: [String: Any] = [
            "from": Self.radioLabel(from),
            "to": Self.radioLabel(to),
        ]
        channel.invokeMethod(
            Self.cellularToCellularMethod,
            arguments: payload
        )
    }

    // MARK: - Radio access technology helpers

    /// Returns a stable string label for a radio-access technology
    /// value. Used both in the channel payload and in logs.
    ///
    /// `NWInterface.RadioAccessTechnology` itself is iOS 13+, but the
    /// 5G NR cases (`.nrSa`, `.nrNsa`) are iOS 14+. We therefore gate
    /// the whole function behind `@available(iOS 14, *)`.
    @available(iOS 14.0, *)
    static func radioLabel(_ radio: NWInterface.RadioAccessTechnology) -> String {
        switch radio {
        case .nrSa:                 return "nrSa"
        case .nrNsa:                return "nrNsa"
        case .lte:                  return "lte"
        case .wcdma:                return "wcdma"
        case .edge:                 return "edge"
        case .gprs:                 return "gprs"
        case .cdma:                 return "cdma"
        case .evdo:                 return "evdo"
        @unknown default:           return "unknown"
        }
    }

    /// Returns true iff the given radio represents a cellular radio.
    /// `NWInterface.RadioAccessTechnology` is iOS 13+, but the 5G NR
    /// cases are iOS 14+, so the whole function is gated.
    @available(iOS 14.0, *)
    static func isCellularRadio(_ radio: NWInterface.RadioAccessTechnology) -> Bool {
        switch radio {
        case .nrSa, .nrNsa, .lte, .wcdma, .edge, .gprs, .cdma, .evdo:
            return true
        @unknown default:
            return false
        }
    }

    /// Classifies a single `NWPathUpdate` as a cellular-to-cellular
    /// transition given the previous and current radio labels read
    /// off the same cellular interface.
    ///
    /// `previous == nil` is the bootstrap case — the first radio we
    /// see on a given interface is treated as the baseline, NOT as a
    /// transition. `current == nil` is treated as "radio disappeared",
    /// which is NOT a cellular-to-cellular transition either (it is a
    /// cellular → none transition that the existing
    /// `Connectivity.onConnectivityChanged` already handles).
    ///
    /// Exposed `static` so the unit tests can validate the rule
    /// without needing a live `NWPathMonitor`. This overload only
    /// touches string labels, not the iOS 14+ enum cases, so it is
    /// safe on iOS 13.
    static func isCellularToCellularTransition(
        previous: String?,
        current: String?
    ) -> Bool {
        guard let previous = previous, let current = current else {
            return false
        }
        guard isCellularRadioLabel(previous),
              isCellularRadioLabel(current) else {
            return false
        }
        return previous != current
    }

    /// Pure helper: is the given label a cellular radio? Mirrors
    /// `isCellularRadio(_:)` but takes the label the channel payload
    /// would carry instead of the strongly-typed enum, so it is safe
    /// to call on iOS 13.
    static func isCellularRadioLabel(_ label: String) -> Bool {
        switch label {
        case "nrSa", "nrNsa", "lte", "wcdma", "edge", "gprs",
             "cdma", "evdo":
            return true
        default:
            return false
        }
    }

    /// Reads the radio-access technology off an `NWInterface`. Wraps
    /// the optional `radioAccessTechnology` property so callers do not
    /// need to deal with `Optional` directly.
    static func radioAccessTechnology(
        for interface: NWInterface
    ) -> NWInterface.RadioAccessTechnology? {
        // `NWInterface.radioAccessTechnology` is iOS 14+. The Podfile
        // minimum is iOS 13.0, so we guard at the type level.
        if #available(iOS 14.0, *) {
            return interface.radioAccessTechnology
        }
        return nil
    }
}
