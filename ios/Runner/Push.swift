import Flutter
import UIKit
import UserNotifications

/// Notifications of friends, and of what Astara Studios announces, for lib/push.dart.
final class Push: NSObject, UNUserNotificationCenterDelegate {
  static let shared = Push()

  private var waiting: [FlutterResult] = []

  func connect(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "switchboard/push", binaryMessenger: messenger)
      .setMethodCallHandler { [unowned self] call, result in
        switch call.method {
        case "signUp":
          signUp(result)
        case "signOff":
          UIApplication.shared.unregisterForRemoteNotifications()
          UNUserNotificationCenter.current().removeAllDeliveredNotifications()
          result(nil)
        case "allowed":
          UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async { result(settings.authorizationStatus != .denied) }
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
  }

  private func signUp(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { allowed, _ in
      DispatchQueue.main.async {
        guard allowed else { return result(nil) }
        self.waiting.append(result)
        UIApplication.shared.registerForRemoteNotifications()
      }
    }
  }

  func signedUp(_ outcome: Result<Data, Error>) {
    let answer: Any
    switch outcome {
    case .success(let token):
      answer = [
        "platform": "ios",
        "token": token.map { String(format: "%02x", $0) }.joined(),
        "sandbox": Push.sandbox,
      ]
    case .failure(let error):
      answer = FlutterError(code: "push", message: error.localizedDescription, details: nil)
    }
    waiting.forEach { $0(answer) }
    waiting = []
  }

  /// Which of Apple's servers knows the token: the one for development, unless the
  /// app came from the App Store or TestFlight, or was signed to be handed out.
  private static let sandbox: Bool = {
    #if targetEnvironment(simulator)
      return true
    #else
      guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
        let profile = try? Data(contentsOf: url),
        let start = profile.range(of: Data("<plist".utf8)),
        let end = profile.range(of: Data("</plist>".utf8)),
        let plist = try? PropertyListSerialization.propertyList(
          from: profile[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
        let entitlements = plist["Entitlements"] as? [String: Any]
      else { return false }
      return entitlements["aps-environment"] as? String == "development"
    #endif
  }()

  // While the app is open.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .sound])
  }

  /// A tap opens the app, and the web page if there is one to read more on.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if let link = response.notification.request.content.userInfo["link"] as? String,
      let url = URL(string: link), url.scheme == "https"
    {
      UIApplication.shared.open(url)
    }
    completionHandler()
  }
}
