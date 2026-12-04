# Telnyx Common - Call Report Guide

This guide explains the data shown in the **Call Report** view in the Telnyx portal — what each section and field means, how it was captured, and how to interpret it when troubleshooting a call. It also cross-references the Call Report Stats API surface in the Telnyx WebRTC SDKs (available since `@telnyx/webrtc` 2.25.20+ on JavaScript, and `telnyx_webrtc` 4.1.0+ / `telnyx_common` 0.2.0+ on Flutter).

## Table of Contents

- [What is a Call Report?](#what-is-a-call-report)
- [Where to find Call Reports](#where-to-find-call-reports)
- [Report structure at a glance](#report-structure-at-a-glance)
- [Summary: what happened on this call](#summary-what-happened-on-this-call)
- [Client info: how the call was configured](#client-info-how-the-call-was-configured)
- [Timeline: call state transitions and events](#timeline-call-state-transitions-and-events)
- [Quality metrics: MOS and warning thresholds](#quality-metrics-mos-and-warning-thresholds)
- [Per-interval WebRTC stats](#per-interval-webrtc-stats)
  - [Connection stats](#connection-stats)
  - [Inbound audio (listening side)](#inbound-audio-listening-side)
  - [Outbound audio (speaking side)](#outbound-audio-speaking-side)
  - [ICE and the network path](#ice-and-the-network-path)
  - [Transport stats](#transport-stats)
  - [Media playout](#media-playout)
  - [Remote RTCP](#remote-rtcp)
- [Reconnects, segments, and flush reasons](#reconnects-segments-and-flush-reasons)
- [Hangup causes](#hangup-causes)
- [Quality warnings reference](#quality-warnings-reference)
- [Quick playbook: reading a bad call](#quick-playbook-reading-a-bad-call)
- [Enabling and tuning call reports](#enabling-and-tuning-call-reports)
- [SDK cross-reference](#sdk-cross-reference)

## What is a Call Report?

A Call Report is a per-call diagnostics bundle collected automatically by the Telnyx WebRTC SDK during a call. While the call is running, the SDK samples the underlying WebRTC peer connection (audio levels, jitter, packet loss, round-trip time, ICE/DTLS state, and so on) on a fixed interval — every 5 seconds by default. When the call ends (or, for long calls, at intermediate checkpoints), the collected data is uploaded to the Telnyx platform, where it surfaces in the portal as the Call Report for that call.

Call reports exist so that you do not need instrumented builds, client-side logging, or user question-and-answer sessions to answer "why did that call sound bad?" — the report contains:

- **Call state transitions** — how the call moved through `new` → `ringing` → `active` → `ended`, with timestamps.
- **The network path** — which ICE candidates were selected, whether media flowed directly, via NAT traversal, or through a TURN relay, and whether the path changed mid-call.
- **Reconnects** — signaling socket drops and ICE re-homing, with the reported cause.
- **Quality metrics** — jitter, packet loss, round-trip time, and a derived Mean Opinion Score (MOS) over time.
- **Media stats** — detailed inbound/outbound RTP statistics for both ends of the call.
- **Hangup causes** — the reason the call ended, including SIP codes where available.

Everything a Call Report contains is produced from the same SDK API that applications can consume directly (see [SDK cross-reference](#sdk-cross-reference)); the portal renders the uploaded payload in a dashboard view.

## Where to find Call Reports

Call reports are available in the Telnyx portal (Mission Control) for calls made with a Telnyx WebRTC SDK that has call reporting enabled:

1. In the portal, open your Voice account and find the call you are interested in (Call Reports / call detail view).
2. Open the call's report. The portal groups the report into the sections described below.

Notes:

- Call reporting is **enabled by default** on the WebRTC SDKs (`enableCallReports: true`), so most calls produce a report without any code change.
- The report is uploaded at the end of the call; very long calls are uploaded as multiple segments (see [Reconnects, segments, and flush reasons](#reconnects-segments-and-flush-reasons)).
- Report capture is per-SDK-instance: the report describes one endpoint's side of the call (its own inbound and outbound media and its view of the connection), not the far end's.

## Report structure at a glance

| Section | What it answers |
| --- | --- |
| Summary | Who called whom, which SDK/version, how long the call lasted |
| Client info | How the SDK was configured for this call (auth, connection, media) |
| Timeline (logs) | What happened, and in what order — state changes, reconnects, errors |
| Quality metrics | Was the audio quality good, and when did it dip? |
| Per-interval stats | What did the network and media streams look like over time? |
| Segments / flush reasons | How the report was chunked, and why a segment was emitted |

## Summary: what happened on this call

The summary block identifies the call and the SDK that produced the report:

| Field | Meaning |
| --- | --- |
| `callId` | Unique identifier for the call. Use this to correlate with the other endpoint's report and with Call Detail Records. |
| `direction` | `inbound` (you received the call) or `outbound` (you placed the call), as seen by the reporting SDK. |
| `destinationNumber` / `callerNumber` | Dialed number (outbound) or caller ID (inbound) when known. |
| `state` | Final (or current) call state, e.g. `done` for a completed call. |
| `durationSeconds` | Total call duration in seconds once the call has ended. |
| `telnyxSessionId`, `telnyxLegId`, `voiceSdkId` | Telnyx platform identifiers for the session, the call leg, and the Voice SDK instance — used server-side to correlate the leg. |
| `sdkVersion` | Version of the Telnyx WebRTC SDK that produced the report. |
| `startTimestamp` / `endTimestamp` | UTC ISO-8601 times the call started and ended. |

Interpretation tips:

- `startTimestamp`/`endTimestamp` are UTC; compare them with the timestamps in the timeline and stats sections, which use the same clock.
- `durationSeconds` counts the connected call; a call that failed during setup will have a short duration even if the UI experience (ringing) was longer.

## Client info: how the call was configured

The client summary mirrors the SDK configuration in effect for the call, so you can spot misconfiguration (wrong region, relay forced on, custom ICE servers) directly from the report. The fields are sanitized: ICE server credentials are never uploaded — only whether a username/credential was configured (`hasUsername` / `hasCredential` flags).

| Field | Meaning |
| --- | --- |
| `authentication.type` | How the SDK authenticated: `login_password`, `token`, or `unknown`. |
| `connection.env`, `connection.host` | The Telnyx environment and the WebSocket host the SDK connected to. |
| `connection.region`, `connection.dc` | The configured/requested region and the resolved data center. Empty `dc`/`region` typically means auto-routing. |
| `connection.rtcIp`, `connection.rtcPort` | Signaling server address the SDK actually reached. |
| `connection.autoReconnect` | Whether the SDK reconnects automatically after a socket drop (`true` by default). |
| `connection.maxReconnectAttempts` | Reconnect attempt cap configured for the session. |
| `media.audio` / `media.video` | Capability flags for this SDK build (WebRTC voice SDKs are audio-only: `video` is `false`). |
| `media.mutedMicOnStart` | Whether the call started with the microphone muted. |
| `media.trickleIce` | Whether trickle ICE was enabled. |
| `media.prefetchIceCandidates` | Whether candidates were gathered before dialing (faster call setup). |
| `media.forceRelayCandidate` | Whether the SDK was asked to use only relay (TURN) candidates. |
| `media.iceServers[]` | Sanitized ICE server list (URLs preserved, credentials redacted). |
| `callReports.*` | The call-report settings themselves: `enabled`, sampling `intervalMs`, `flushIntervalMs`, log level and cap. |

Interpretation tips:

- If users report "it only fails on the corporate VPN", check `media.iceServers` and `forceRelayCandidate` first — restrictive networks often need a working TURN (relay) path.
- A mismatch between `connection.region` and the region you expected indicates the SDK fell back or auto-routed elsewhere.

## Timeline: call state transitions and events

The report includes a structured event log with UTC timestamps, a level (`debug`, `info`, `warning`, `error`), a message, and context. This is the best section for answering "what happened, and when?" Events you will typically see:

| Event | Interpretation |
| --- | --- |
| `callStarted` | The SDK created the call; context includes direction and numbers. |
| `callStateChanged` | A call state transition, with `fromState` → `toState`. |
| `iceConnectionStateChanged` | The ICE connection state changed (e.g. `checking` → `connected`). |
| `signalingStateChanged` | The signaling/WebSocket session state changed. |
| `iceGatheringStateChanged` | ICE candidate gathering started/completed. |
| `callEnded` | The call finished; context includes the termination reason. |

Call states map to the SDK's `CallState` enum:

| State | Meaning |
| --- | --- |
| `newCall` | Call created, not yet connected. |
| `connecting` | Connecting to the remote endpoint. |
| `ringing` | Waiting for the far end to answer. |
| `active` | Call fully connected; audio should be flowing. |
| `held` | Call on hold. |
| `reconnecting` | Connection lost; the SDK is trying to recover (a network reason is attached). |
| `renegotiation` | ICE renegotiation to recover the media path without dropping the call. |
| `dropped` | Recovery window expired; the call was lost (a network reason is attached). |
| `done` | Call finished; a termination reason may be attached. |
| `error` | The call failed during setup or processing. |

Reconnect-related states carry a **network reason**: `networkSwitch`, `networkLost`, `airplaneMode`, or `serverError`. For example, `reconnecting` with `networkLost` means the OS reported the interface went down (e.g., Wi-Fi to cellular handoff), while `serverError` points at the signaling server side.

Interpretation tips:

- A healthy call transitions `newCall` → `connecting` → `ringing` → `active` once. Repeated `reconnecting`/`renegotiation` cycles point at an unstable path — correlate with the ICE section below.
- Long gaps between `ringing` and `active` indicate network or device issues during setup rather than quality problems once connected.

## Quality metrics: MOS and warning thresholds

The SDK computes an estimated **Mean Opinion Score (MOS)** per interval from the network inputs (round-trip time, jitter, packet loss) using the ITU-T G.107 E-Model (simplified for WebRTC audio). MOS is the headline number for call quality:

| MOS range | Quality | What users experience |
| --- | --- | --- |
| 4.5 – 4.3 | Excellent | Clear, imperceptible impairment |
| 4.2 – 4.1 | Good | Fine for business use |
| 4.0 – 3.7 | Fair | Noticeable but usable; some listening fatigue |
| 3.6 – 3.1 | Poor | Complaints likely; choppiness or delay |
| ≤ 3.0 | Bad | Unacceptable for normal conversation |

Thresholds used by the SDK's quality monitor (a warning is raised only after a condition persists for 3 consecutive intervals — 15 seconds at the default 5-second cadence):

| Metric | Threshold | Why it matters |
| --- | --- | --- |
| Round-trip time (RTT) | > 400 ms | Perceptible conversational delay |
| Jitter | > 30 ms | Crackling, choppiness, robotic audio |
| Packet loss | > 1% per interval | Dropouts, garbled words |
| MOS | < 3.5 | Composite quality below usable threshold |
| Local mic level | < 0.001 | Silence detected on the outbound side (muted or faulty microphone) |
| Inbound audio level | < 0.001 while RTP still flows | Silence from the far end |

Audio-level silence is treated carefully: once real audio has been observed on a stream, roughly 30 seconds of sustained silence raises a `LOW_LOCAL_AUDIO` / `LOW_INBOUND_AUDIO` warning — this avoids false alarms during call setup, when the remote party has not started speaking yet.

Interpretation tips:

- Look at **when** MOS dips: a single interval is rarely a user complaint; sustained dips across many intervals are.
- If MOS is low but RTT/jitter/loss look fine, check whether inbound audio was actually silent (`audioLevelAvg ≈ 0`) — a "bad quality" report is sometimes "no one spoke".
- Compare the local report with the far end's report for the same `callId`: one-sided quality problems (e.g., one side muted) are easy to identify this way.

## Per-interval WebRTC stats

The heart of the report is the ordered list of per-interval samples. Each interval covers a time slice (5 seconds by default, matching `callReportInterval`) and contains whatever subset of stats the SDK could collect in that window.

### Connection stats

Aggregate connection counters with the average round-trip time for the interval.

| Field | Meaning |
| --- | --- |
| `roundTripTimeAvg` | Average RTT (seconds) over the interval. **Convert to ms for reading** (`0.2` → 200 ms). Under ~150 ms is healthy; 150–400 ms is noticeable; > 400 ms triggers `HIGH_RTT`. |
| `packetsSent` / `packetsReceived` | Packets over the connection in the interval. |
| `bytesSent` / `bytesReceived` | Bytes over the connection. A flat `bytesReceived` while the call is active means no media is arriving (`LOW_BYTES_RECEIVED`). |

### Inbound audio (listening side)

What this endpoint received from the network, per interval.

| Field | Meaning | Healthy reading |
| --- | --- | --- |
| `packetsReceived` | RTP audio packets received. | Steadily increasing while active. |
| `packetsLost` | Packets lost in transit (cumulative). Watch the *rate* per interval, not the cumulative total — 1%+ sustained triggers `HIGH_PACKET_LOSS`. | < 1% per interval. |
| `packetsDiscarded` | Received packets that were discarded (e.g., arrived too late). | Small relative to received. |
| `jitterAvg` | Average arrival-time variance (ms) for the interval. | < 30 ms. |
| `audioLevelAvg` | Average audio level (0.0–1.0) of received audio. | > 0.001 while someone is speaking. |
| `bitrateAvg` | Average inbound audio bitrate. | Matches the negotiated codec's expectation. |
| `jitterBufferDelay` / `jitterBufferEmittedCount` | Total delay added by the jitter buffer and samples emitted. Rising delay with loss means the buffer is stretching to compensate. | Stable. |
| `jitterBufferTargetDelay` / `jitterBufferMinimumDelay` | The adaptive target (and its floor) for the playout buffer. Rising values mean the decoder is trading latency for smoothness. | Stable. |
| `concealedSamples` / `concealmentEvents` | Audio synthesized to hide lost packets, and how often concealment kicked in. Rising concealment = audible dropouts. | Near zero on healthy networks. |
| `fecPacketsReceived` / `fecPacketsDiscarded` | Forward-error-correction redundancy packets received/discarded. | Present when FEC is negotiated. |
| `codec` | Negotiated codec (mime type, clock rate, channels). | — |

### Outbound audio (speaking side)

What this endpoint sent, per interval.

| Field | Meaning | Healthy reading |
| --- | --- | --- |
| `packetsSent` / `bytesSent` | RTP audio sent. | Flat while active means nothing is being sent (`LOW_BYTES_SENT`): muted mic, blocked capture, or dead network. |
| `audioLevelAvg` | Average level (0.0–1.0) of the sent audio. | > 0.001 while speaking. Near zero = muted or failing mic. |
| `bitrateAvg` / `targetBitrate` | Achieved vs. targeted encoder bitrate. | Close together. |
| `active` | Whether the RTP stream is actively sending. | `true` while connected. |
| `nackCount` | Retransmission requests made by the remote side for our audio. | Low. |
| `localTrack` | Snapshot of the sender track (label, enabled, muted, settings) — confirms the mic that was captured. | — |
| `mediaSource` | Capture-side counters, including `echoReturnLoss` / `echoReturnLossEnhancement` (echo cancellation quality) and `totalAudioEnergy`. | — |

### ICE and the network path

This is where you read **how** the media is flowing. The report captures the selected candidate pair each interval: its local and remote candidates, the pair state, and connectivity-check counters.

| Field | Meaning |
| --- | --- |
| `local` / `remote` (candidate) | The selected pair's endpoints: `address`, `port`, `protocol` (udp/tcp), `candidateType`, `networkType` (wifi/ethernet/cellular...), `priority`, and `relatedAddress`/`relatedPort` for reflexive or relay candidates. |
| `state` | Pair state, e.g. `succeeded`. |
| `nominated` | The pair is the agreed, in-use pair. |
| `writable` | The pair accepts outgoing checks. |
| `requestsSent` / `responsesReceived` | Connectivity-check activity on this pair. |

Candidate types — the core of reading a network path:

| Candidate type | Meaning |
| --- | --- |
| `host` | Local network interface address. Direct path, no server needed. |
| `srflx` | Server-reflexive: your address as seen through a NAT (via STUN). Direct path after NAT traversal. |
| `prflx` | Peer-reflexive: discovered during checks (e.g., after a path change). |
| `relay` | Media flows through a TURN relay server. Most robust (and most commonly required on restrictive/VPN networks), adds a small amount of latency. |

Interpretation tips:

- **Direct path** (`host`/`srflx` on both ends) has the lowest latency; **relay** paths are expected on symmetric-NAT or corporate networks — that alone is not a problem, but relay + high RTT together are.
- If `selectedCandidatePairChanges` rises during the call (see [Transport stats](#transport-stats)) or the timeline shows a candidate-pair change, the network path shifted mid-call (Wi-Fi ↔ cellular handoff, NAT rebinding) — a classic cause of a brief audio dropout.
- Repeated ICE state `disconnected` → `connected` cycles mean the path keeps flapping; if the SDK cannot recover, the call ends up `dropped`.

### Transport stats

| Field | Meaning |
| --- | --- |
| `iceState` | The ICE connection state for the interval (`new`, `checking`, `connected`, `completed`, `disconnected`, `failed`, `closed`). |
| `dtlsState` | DTLS handshake state (`new`, `connecting`, `connected`, `closed`, `failed`). Media is encrypted with SRTP after DTLS completes. |
| `srtpCipher` / `tlsVersion` | Security parameters in use. |
| `selectedCandidatePairChanges` | How many times the selected pair changed in this interval. Any non-zero value = the media path moved. |
| `selectedCandidatePairId` | Stable identifier of the selected pair (tie to the ICE section). |

### Media playout

Playout-side stats for audio actually delivered to the speaker.

| Field | Meaning |
| --- | --- |
| `synthesizedSamples` / `synthesizedDuration` | Samples/duration synthesized (comfort noise or concealment) — mirrors concealment from the inbound stats. |
| `totalPlayoutDelay` | Total delay inserted before playout. |
| `totalSampleCount` | Samples delivered to the device. |

### Remote RTCP

The far end's own view of the stream this endpoint sends — included via RTCP receiver/sender reports.

| Field | Meaning |
| --- | --- |
| `inbound.fractionLost` / `jitter` / `roundTripTime` / `nackCount` | The remote side's measured loss, jitter, RTT and retransmission requests for audio we sent them. **This is the remote half of the quality picture** — compare it with our local outbound stats. |
| `outbound.roundTripTime` / `totalPacketSendDelay` | One-way-path diagnostics from the sender-report side. |

Interpretation tips:

- If the *local* report says audio was fine but `remoteRtcp.inbound.fractionLost` is high, the loss is happening toward the far end (or the far end's network is the problem) — the two halves of the report triangulate where the problem lives.

## Reconnects, segments, and flush reasons

Long calls (or calls whose socket drops) produce a report in segments. Each segment carries a `segment` index and, for intermediate segments, a `flushReason`:

| Flush reason | Meaning |
| --- | --- |
| `safety-interval` | Periodic checkpoint upload (default every 180 s) so a crash never loses the whole call's history. |
| `buffer-limit` | The in-memory stats buffer filled (≈300 intervals ≈ 25 minutes at the default cadence). |
| `manual` | The application explicitly requested a flush. |
| `socket-close` | The signaling WebSocket closed; the SDK flushed so far-collected data survived. |
| `socket-error` | The socket errored; same intent as above. |

Reconnects show up in three places, and all three should agree on a story:

1. **Timeline** — `reconnecting`/`renegotiation`/`dropped` states with their network reasons, plus socket close/error events with codes.
2. **ICE/transport sections** — ICE state changes and candidate-pair changes around the same timestamps.
3. **Flush reasons** — a `socket-close`/`socket-error` segment boundary indicates the signaling path broke at that time.

A single reconnect that the SDK recovered from (state returns to `active`) is normal mobile behavior (network handoffs); repeated unrecovered reconnects ending in `dropped` are worth investigating with the playbook below.

## Hangup causes

When the call ends, the report's final `callEnded` log entry and the `done` call state carry the termination reason:

| Field | Meaning |
| --- | --- |
| `cause` | Human-readable cause name, e.g. `NORMAL_CLEARING`, `USER_BUSY`. |
| `causeCode` | Numeric SIP/Q.850-style cause code. |
| `sipCode` | SIP response code, e.g. `403`, `486`, `503`. |
| `sipReason` | Server-provided reason phrase when available. |

Common causes:

| Code | Cause | Typical interpretation |
| --- | --- | --- |
| 16 | `NORMAL_CLEARING` | Clean hangup by one of the parties. Nothing to investigate. |
| 487 | `ORIGINATOR_CANCEL` | The caller cancelled (e.g., hangup before answer, or an internal timeout cancelled the call). |
| 17 | `USER_BUSY` | The destination was busy. |
| 21 | `CALL_REJECTED` | The call was rejected. |
| 1 | `UNALLOCATED_NUMBER` | The dialed number does not exist. |
| 41 | `NORMAL_TEMPORARY_FAILURE` | Temporary network/gateway failure — retry usually works; clusters of these are infrastructure-level. |
| 602 | `ALLOTTED_TIMEOUT` | Allotted time for the call attempt expired. |
| 88 | `INCOMPATIBLE_DESTINATION` | Destination cannot accept the call (codec/capability mismatch). |
| 102 | `RECOVERY_ON_TIMER_EXPIRE` | Protocol timer expired (often a stalled signaling path). |
| 96 | `MANDATORY_IE_MISSING` | Malformed signaling message. |
| 608 | `INVALID_GATEWAY` | Routing/gateway configuration problem. |

For calls that never connected, check whether `sipCode`/`sipReason` explain the rejection (auth, number validity, country restrictions) before assuming a network problem.

## Quality warnings reference

The SDK raises structured warnings while monitoring call quality. When a condition persists (3 consecutive intervals by default) a warning is emitted on the SDK surface; the corresponding condition is also reflected in the report. Codes to know:

| Code | Warning | Meaning |
| --- | --- | --- |
| 31001 | `HIGH_RTT` | RTT above ~400 ms for consecutive samples — perceptible delay. |
| 31002 | `HIGH_JITTER` | Jitter above ~30 ms — crackling/choppy audio. |
| 31003 | `HIGH_PACKET_LOSS` | Loss above ~1% per interval — dropouts. |
| 31004 | `LOW_MOS` | Estimated MOS below 3.5 — composite quality degraded. |
| 31005 | `LOW_LOCAL_AUDIO` | Local mic level near zero (muted, blocked, or faulty mic). |
| 31006 | `LOW_INBOUND_AUDIO` | Inbound audio near zero while RTP flows — far-end silence or one-way audio. |
| 32001 | `LOW_BYTES_RECEIVED` | No bytes received for several intervals — media path stalled. |
| 32002 | `LOW_BYTES_SENT` | No bytes sent for several intervals — capture or uplink stalled. |
| 33001 | `ICE_CONNECTIVITY_LOST` | ICE went to `disconnected` — the selected path broke. |
| 33002 | `ICE_GATHERING_TIMEOUT` | Candidate gathering timed out — STUN/TURN likely blocked. |
| 33003 | `ICE_GATHERING_EMPTY` | No candidates gathered — firewall blocking all candidates. |
| 33004 | `PEER_CONNECTION_FAILED` | Peer connection entered `failed` — recovery attempt follows. |
| 33005 | `ONLY_HOST_ICE_CANDIDATES` | Only host candidates found — server-reflexive paths unavailable (STUN/TURN blocked). |
| 33008 | `ICE_CANDIDATE_PAIR_CHANGED` | Selected pair changed mid-call — network path shift. |
| 36003 | `SIGNALING_RECOVERY_REQUIRED` | Signaling path unhealthy; SDK will reconnect. |
| 36004 | `MEDIA_RECOVERY_REQUIRED` | Media path unhealthy; SDK will attempt ICE restart. |
| 36005 | `RECONNECTION_FAILED_WITH_NO_AUTO_RECONNECT` | Socket closed with auto-reconnect disabled; expect the call to end. |

If the same warning repeats across several of your users' calls in the same network, the network is usually the variable, not the SDK.

## Quick playbook: reading a bad call

1. **Confirm the call identity** — summary: right call, right direction, sane duration.
2. **Scan the timeline** — where did states change? Reconnects? Warnings? Note the first anomaly; everything after it is usually downstream.
3. **Check quality metrics over time** — one interval vs. sustained; correlate dips with timeline events.
4. **Read the network path** — did media flow direct or via relay? Did the candidate pair change? Did ICE drop (`disconnected`) and recover?
5. **Look at media stats at the dip** — rising `concealedSamples`, rising `jitterBufferDelay`, loss percentage, audio levels. Levels near zero identify "one side was silent" problems that are not network problems at all.
6. **Check the far end's report** for the same `callId` — one-sided vs. two-sided problems point to different culprits (device/mic vs. network).
7. **Finish with the hangup cause** — clean clearings need no action; abnormal causes route the investigation (auth, routing, timers).

## Enabling and tuning call reports

Call reporting is on by default. The knobs live on the `CredentialConfig`/`TokenConfig` objects (re-exported by `telnyx_common` from `telnyx_webrtc`):

> **Config pass-through caveat:** as of `telnyx_common` 0.2.x, call-report settings set on the commons credential/token config are **not** forwarded to `telnyx_webrtc`: `TelnyxVoipClient.login`/`loginWithToken` hand the config to `SessionManager`, which rebuilds it with the Commons SDK identity (`withCommonsCredentialIdentity`/`withCommonsTokenIdentity`) and currently resets every call-report knob to the default shown below before connecting. Reports are still collected and uploaded, with the defaults — including if you set `enableCallReports: false` on the commons config. The knobs take effect when a config reaches `telnyx_webrtc` directly (low-level integration); a pass-through fix is needed in `telnyx_common` before commons-level tuning works.

| Config | Default | Meaning |
| --- | --- | --- |
| `enableCallReports` | `true` | Master switch for call report collection and upload. |
| `callReportInterval` | `5000` | Stats sampling cadence in milliseconds. |
| `callReportFlushInterval` | `180000` | Intermediate-segment checkpoint cadence (long-call crash protection). |
| `callReportLogLevel` | `debug` | Minimum level for structured log entries included in the report. |
| `callReportMaxLogEntries` | `1000` | Cap on buffered log entries per report. |
| `debugOutput` | `socket` | Where reports are delivered (`socket` = upload to the platform). |

Notes:

- Reports are delivered in segments. While a call runs, intermediate segments are uploaded: a `safety-interval` checkpoint fires roughly every `callReportFlushInterval` (default 180 s) once the call has stats or logs buffered, and a `buffer-limit` segment flushes when the sampled-interval buffer reaches ~300 intervals (about 25 minutes at the default 5 s sampling) or the buffered log entries reach ~800. The final complete report uploads at call end — see [Reconnects, segments, and flush reasons](#reconnects-segments-and-flush-reasons).
- `telnyx_common`'s internal config copy (push-token injection at login, token rotation) preserves these fields, but the connection is then rebuilt with the Commons SDK identity, which resets them — so knobs set through `telnyx_common` do not reach the platform (see the caveat above).

## SDK cross-reference

Call reports are produced by the Telnyx WebRTC SDK family and rendered identically in the portal regardless of platform:

- **JavaScript**: the Call Report Stats API is available in `@telnyx/webrtc` **2.25.20 and later**. `call.getStats(callback, constraints)` exposes the live per-interval stats to your application while the call runs, in addition to the automatic report upload.
- **Flutter**: `telnyx_webrtc` 4.1.0+ collects reports automatically (upload at call end), 4.2.0+ adds ICE candidate details and lifecycle logs, 4.3.0 adds call timings, and 4.5.0+ adds the client configuration summary, transport and codec details, extended RTP/RTCP stats, and VPN-path detection with relay-only recovery. `telnyx_common` 0.2.x depends on `telnyx_webrtc` ≥ 4.2 (the current development branch pins `^4.5.1` for the extended report fields), but does not forward call-report config changes — see the pass-through caveat under [Enabling and tuning call reports](#enabling-and-tuning-call-reports).
- **Live quality in your app**: consume `Call.callQualityMetrics` (MOS, jitter, RTT, audio levels) and `TelnyxVoipClient.connectionMetrics` (WebSocket health: quality, jitter, missed pings) streams to mirror the portal's view of a call inside your own UI.

Where the two differ, the underlying WebRTC statistics are identical — the SDKs differ only in what portion of the report is populated on each platform.
