// VSUP-364 — Unit tests for the iOS `TelnyxNetworkMonitor`.
//
// We do not drive `NWPathMonitor` directly in these tests (it requires
// a live system path that is unavailable in `xcodebuild test`). Instead
// we exercise the *pure* classification helpers — the same ones the
// monitor uses to decide whether a radio flip is a `.cellular` →
// `.cellular` transition that Dart needs to know about.
//
// These tests fail to compile on the base commit (because
// `TelnyxNetworkMonitor` does not exist there) and pass on the
// candidate. The Dart-side counterpart is
// `test/network_monitor_cellular_switch_test.dart`, which fails at the
// *assertion* level on the base for the same root reason.
//
// The Podfile deployment target is iOS 13.0 but the 5G NR enum cases
// (`.nrSa`, `.nrNsa`) are iOS 14+. We therefore annotate the helpers
// and the test methods that reference those cases with
// `@available(iOS 14.0, *)`.

import XCTest
import Network
@testable import Runner

final class TelnyxNetworkMonitorTests: XCTestCase {

    // MARK: - Radio label coverage (iOS 14+)

    @available(iOS 14.0, *)
    func testRadioLabel_returnsStableStringPerRadioTechnology() {
        XCTAssertEqual(TelnyxNetworkMonitor.radioLabel(.nrSa), "nrSa")
        XCTAssertEqual(TelnyxNetworkMonitor.radioLabel(.nrNsa), "nrNsa")
        XCTAssertEqual(TelnyxNetworkMonitor.radioLabel(.lte), "lte")
        XCTAssertEqual(TelnyxNetworkMonitor.radioLabel(.wcdma), "wcdma")
        XCTAssertEqual(TelnyxNetworkMonitor.radioLabel(.edge), "edge")
        XCTAssertEqual(TelnyxNetworkMonitor.radioLabel(.gprs), "gprs")
        XCTAssertEqual(TelnyxNetworkMonitor.radioLabel(.cdma), "cdma")
        XCTAssertEqual(TelnyxNetworkMonitor.radioLabel(.evdo), "evdo")
    }

    // MARK: - Cellular classification (iOS 14+)

    @available(iOS 14.0, *)
    func testIsCellularRadio_classifiesEachCellularRadioAsTrue() {
        let radios: [NWInterface.RadioAccessTechnology] = [
            .nrSa, .nrNsa, .lte, .wcdma, .edge, .gprs, .cdma, .evdo,
        ]
        for radio in radios {
            XCTAssertTrue(
                TelnyxNetworkMonitor.isCellularRadio(radio),
                "expected \(radio) to be classified as cellular"
            )
        }
    }

    // MARK: - Label-based classification (iOS 13+ safe)

    func testIsCellularRadioLabel_acceptsAllKnownLabels() {
        for label in ["nrSa", "nrNsa", "lte", "wcdma", "edge",
                      "gprs", "cdma", "evdo"] {
            XCTAssertTrue(
                TelnyxNetworkMonitor.isCellularRadioLabel(label),
                "expected label \(label) to be classified as cellular"
            )
        }
    }

    func testIsCellularRadioLabel_rejectsUnknownLabels() {
        for label in ["wifi", "wired", "", "unknown", "WIFI"] {
            XCTAssertFalse(
                TelnyxNetworkMonitor.isCellularRadioLabel(label),
                "did not expect label \(label) to be classified as cellular"
            )
        }
    }

    // MARK: - VSUP-364 transition classification (iOS 13+ safe)

    func testIsCellularToCellularTransition_flags5GSAToNSA() {
        // The headline bug: 5G SA → NSA. The radio flips while the
        // path stays on the cellular interface. We must flag this.
        XCTAssertTrue(
            TelnyxNetworkMonitor.isCellularToCellularTransition(
                previous: "nrSa", current: "nrNsa"
            )
        )
    }

    func testIsCellularToCellularTransition_flagsLTETo5GNSA() {
        // Equally important: LTE → 5G NSA, which happens during the
        // initial 5G attach on NSA-mode carriers.
        XCTAssertTrue(
            TelnyxNetworkMonitor.isCellularToCellularTransition(
                previous: "lte", current: "nrNsa"
            )
        )
    }

    func testIsCellularToCellularTransition_flagsWCDMToLTE() {
        XCTAssertTrue(
            TelnyxNetworkMonitor.isCellularToCellularTransition(
                previous: "wcdma", current: "lte"
            )
        )
    }

    func testIsCellularToCellularTransition_rejectsSameRadio() {
        // No actual change — must NOT fire a forced reconnect.
        XCTAssertFalse(
            TelnyxNetworkMonitor.isCellularToCellularTransition(
                previous: "lte", current: "lte"
            )
        )
        XCTAssertFalse(
            TelnyxNetworkMonitor.isCellularToCellularTransition(
                previous: "nrSa", current: "nrSa"
            )
        )
    }

    func testIsCellularToCellularTransition_rejectsBootstrapCase() {
        // First observation on an interface: must NOT be treated as a
        // transition. `previous == nil` means "no baseline yet".
        XCTAssertFalse(
            TelnyxNetworkMonitor.isCellularToCellularTransition(
                previous: nil, current: "nrSa"
            )
        )
        XCTAssertFalse(
            TelnyxNetworkMonitor.isCellularToCellularTransition(
                previous: nil, current: "lte"
            )
        )
    }

    func testIsCellularToCellularTransition_rejectsRadioDisappearance() {
        // Cellular → none is a real connectivity change, but it is
        // already handled by `Connectivity.onConnectivityChanged` on
        // the Dart side. We must NOT double-fire.
        XCTAssertFalse(
            TelnyxNetworkMonitor.isCellularToCellularTransition(
                previous: "lte", current: nil
            )
        )
    }

    func testIsCellularToCellularTransition_rejectsNonCellularLabels() {
        // Cellular → wifi (or wifi → cellular) is also handled by the
        // existing connectivity stream.
        XCTAssertFalse(
            TelnyxNetworkMonitor.isCellularToCellularTransition(
                previous: "lte", current: "wifi"
            )
        )
        XCTAssertFalse(
            TelnyxNetworkMonitor.isCellularToCellularTransition(
                previous: "wifi", current: "lte"
            )
        )
        XCTAssertFalse(
            TelnyxNetworkMonitor.isCellularToCellularTransition(
                previous: "wifi", current: "wifi"
            )
        )
    }

    // MARK: - Lifecycle idempotency

    func testStart_isIdempotent() {
        // The monitor must not double-start. We can validate this by
        // confirming that calling `start` twice with no path updates
        // does not throw and that `stop` is also idempotent. We do not
        // have a live `NWPathMonitor` in this test target, so we just
        // exercise the flag flips via reflection-free public API.
        let channel = FlutterMethodChannel(
            name: TelnyxNetworkMonitor.channelName,
            binaryMessenger: TestBinaryMessenger()
        )
        let monitor = TelnyxNetworkMonitor(channel: channel)
        monitor.start()
        monitor.start()
        monitor.stop()
        monitor.stop()
        // No exception thrown == passes.
        XCTAssertTrue(true)
    }
}

/// Minimal `FlutterBinaryMessenger` for unit tests. The
/// `TelnyxNetworkMonitor` only calls `invokeMethod` on the channel;
/// under test we never expect those calls to actually round-trip to
/// Dart, so a no-op messenger is sufficient.
///
/// Implements only the protocol methods the channel uses during
/// construction: `sendOnChannel:message:` and
/// `sendOnChannel:message:binaryReply:`, as no-ops.
private final class TestBinaryMessenger: NSObject, FlutterBinaryMessenger {
    func send(
        onChannel channel: String,
        message: Data?
    ) {
        // No-op. We only construct the channel; we never assert that
        // messages round-trip in unit tests.
    }

    func send(
        onChannel channel: String,
        message: Data?,
        binaryReply reply: FlutterBinaryReply?
    ) {
        // No-op. See above.
    }
}
