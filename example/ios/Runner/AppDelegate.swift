import UIKit
import AVFAudio
import CallKit
import PushKit
import Flutter
import flutter_callkit_incoming
import WebRTC

@main
@objc class AppDelegate: FlutterAppDelegate, PKPushRegistryDelegate, CallkitIncomingAppDelegate {
    func onAccept(_ call: flutter_callkit_incoming.Call, _ action: CXAnswerCallAction) {
        print("[iOS_PUSH_DEBUG] AppDelegate - onAccept called by CallKit for call ID: \\(call.uuid)")
        action.fulfill()
        
    }
    
    func onDecline(_ call: flutter_callkit_incoming.Call, _ action: CXEndCallAction) {
        print("onRunner ::  Decline")
        action.fulfill()
    }
    
    func onEnd(_ call: flutter_callkit_incoming.Call, _ action: CXEndCallAction) {
        print("onRunner ::  End")
        action.fulfill()
    }
    
    func onTimeOut(_ call: flutter_callkit_incoming.Call) {
        print("onRunner ::  TimeOut")
    }
    
    func didActivateAudioSession(_ audioSession: AVAudioSession) {
        print("onRunner  :: Activate Audio Session")

        RTCAudioSession.sharedInstance().audioSessionDidActivate(audioSession)
        RTCAudioSession.sharedInstance().isAudioEnabled = true
    }
    
    func didDeactivateAudioSession(_ audioSession: AVAudioSession) {
        print("onRunner  :: DeActivate Audio Session")

        RTCAudioSession.sharedInstance().audioSessionDidDeactivate(audioSession)
        RTCAudioSession.sharedInstance().isAudioEnabled = false
    }
    
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
      
      //Setup VOIP
      let mainQueue = DispatchQueue.main
      let voipRegistry: PKPushRegistry = PKPushRegistry(queue: mainQueue)
      voipRegistry.delegate = self
      voipRegistry.desiredPushTypes = [PKPushType.voIP]

      RTCAudioSession.sharedInstance().useManualAudio = true
      RTCAudioSession.sharedInstance().isAudioEnabled = false

      // VSUP-364: Spin up the cellular-to-cellular network monitor so
      // the Dart layer can react to 5G SA → NSA (and similar) handovers
      // without waiting for the underlying telnyx_webrtc SDK's passive
      // three-second `_signalingHealthyWindow`.
      let flutterViewController = window?.rootViewController
          as? FlutterViewController
      if let messenger = flutterViewController?.binaryMessenger {
          let networkMonitorChannel = FlutterMethodChannel(
              name: TelnyxNetworkMonitor.channelName,
              binaryMessenger: messenger
          )
          let networkMonitor = TelnyxNetworkMonitor(channel: networkMonitorChannel)
          networkMonitorChannel.setMethodCallHandler { (call, result) in
              switch call.method {
              case TelnyxNetworkMonitor.startMethod:
                  networkMonitor.start()
                  result(nil)
              case TelnyxNetworkMonitor.stopMethod:
                  networkMonitor.stop()
                  result(nil)
              default:
                  result(FlutterMethodNotImplemented)
              }
          }
          networkMonitor.start()
      } else {
          NSLog("TelnyxNetworkMonitor: no FlutterViewController available; " +
                "network monitor not started.")
      }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
    
    // Call back from Recent history
        override func application(_ application: UIApplication,
                                  continue userActivity: NSUserActivity,
                                  restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
            
            guard let handleObj = userActivity.handle else {
                return false
            }
            
            guard let isVideo = userActivity.isVideo else {
                return false
            }
            let nameCaller = handleObj.getDecryptHandle()["nameCaller"] as? String ?? ""
            let handle = handleObj.getDecryptHandle()["handle"] as? String ?? ""
            let data = flutter_callkit_incoming.Data(id: UUID().uuidString, nameCaller: nameCaller, handle: handle, type: isVideo ? 1 : 0)
            //set more data...
            data.nameCaller = "Johnny"
            SwiftFlutterCallkitIncomingPlugin.sharedInstance?.startCall(data, fromPushKit: true)
            
        
            return super.application(application, continue: userActivity, restorationHandler: restorationHandler)
        }
        
        // Handle updated push credentials
        func pushRegistry(_ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType) {
            print(credentials.token)
            let deviceToken = credentials.token.map { String(format: "%02x", $0) }.joined()
            print(deviceToken)
            //Save deviceToken to your server
            SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP(deviceToken)
        }
        
        func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
            print("didInvalidatePushTokenFor")
            SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP("")
        }
        
        // Handle incoming pushes
        func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType, completion: @escaping () -> Void) {
            print("[iOS_PUSH_DEBUG] AppDelegate - didReceiveIncomingPushWith payload: \\(payload.dictionaryPayload)")
            guard type == .voIP else { return }
            
            // Check for missed call notification (SDK 4.0.0+)
            // When a call is missed or cancelled, the server sends a "Missed call!" push.
            // We must dismiss CallKit immediately to avoid showing stale call UI.
            if let aps = payload.dictionaryPayload["aps"] as? [String: Any],
               let alert = aps["alert"] as? String,
               alert == "Missed call!" {
                print("[iOS_PUSH_DEBUG] AppDelegate - Received missed call notification, dismissing CallKit")
                
                if let metadata = payload.dictionaryPayload["metadata"] as? [String: Any] {
                    var callID = UUID().uuidString
                    if let newCallId = metadata["call_id"] as? String, !newCallId.isEmpty {
                        callID = newCallId
                    }
                    
                    let data = flutter_callkit_incoming.Data(id: callID, nameCaller: "", handle: "", type: 0)
                    data.uuid = callID
                    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.endCall(data)
                }
                
                completion()
                return
            }
            
            if let metadata = payload.dictionaryPayload["metadata"] as? [String: Any] {
                var callID = UUID.init().uuidString
                if let newCallId = (metadata["call_id"] as? String),
                   !newCallId.isEmpty {
                    callID = newCallId
                }
                let callerName = (metadata["caller_name"] as? String) ?? ""
                let callerNumber = (metadata["caller_number"] as? String) ?? ""
                
                let id = payload.dictionaryPayload["call_id"] as? String ??  UUID().uuidString
                let isVideo = payload.dictionaryPayload["isVideo"] as? Bool ?? false
                
                let data = flutter_callkit_incoming.Data(id: id, nameCaller: callerName, handle: callerNumber, type: isVideo ? 1 : 0)
                data.extra = payload.dictionaryPayload as NSDictionary
                data.normalHandle = 1
                print("\(callerName)")
              
                
                let caller = callerName.isEmpty ? (callerNumber.isEmpty ? "Unknown" : callerNumber) : callerName
                let uuid = UUID(uuidString: callID)
                
                //set more data
                //data.iconName = ...
                data.uuid = uuid!.uuidString
                data.nameCaller = caller
                print("[iOS_PUSH_DEBUG] AppDelegate - Before SwiftFlutterCallkitIncomingPlugin.sharedInstance?.showCallkitIncoming. Data: \\(data)")
                SwiftFlutterCallkitIncomingPlugin.sharedInstance?.showCallkitIncoming(data, fromPushKit: true)

                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                   print("[iOS_PUSH_DEBUG] AppDelegate - Calling completion() for didReceiveIncomingPushWith")
                   completion()
                }
            }
        }
}
