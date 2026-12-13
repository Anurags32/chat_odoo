import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let notificationChannelName = "com.example.nspl_odoo/notifications"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Required so iOS delivers foreground alerts and UNTextInputNotificationAction
    // quick-reply callbacks reliably even on cold/background wake.
    UNUserNotificationCenter.current().delegate = self
    registerChatNotificationCategories()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: notificationChannelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "getNotificationCapabilities":
        UNUserNotificationCenter.current().getNotificationSettings { settings in
          DispatchQueue.main.async {
            let enabled =
              settings.authorizationStatus == .authorized ||
              settings.authorizationStatus == .provisional ||
              settings.authorizationStatus == .ephemeral
            result([
              "platform": "ios",
              "areNotificationsEnabled": enabled,
              "supportsDirectReply": true,
              "supportsMessagingStyle": false,
              "supportsNotificationGrouping": true
            ])
          }
        }
      case "clearBadge":
        DispatchQueue.main.async {
          if #available(iOS 16.0, *) {
            UNUserNotificationCenter.current().setBadgeCount(0) { _ in }
          } else {
            UIApplication.shared.applicationIconBadgeNumber = 0
          }
          result(true)
        }
      case "cancelGroupSummaryIfEmpty":
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    _ = self
  }

  /// Register native iOS `chat_messages` notification category at launch so APNs
  /// remote notifications with `"category": "chat_messages"` display inline Quick Reply
  /// even before Dart plugins initialize.
  private func registerChatNotificationCategories() {
    let replyAction = UNTextInputNotificationAction(
      identifier: "reply_action",
      title: "Reply",
      options: [],
      textInputButtonTitle: "Send",
      textInputPlaceholder: "Type a message..."
    )

    let markReadAction = UNNotificationAction(
      identifier: "mark_read_action",
      title: "Mark as read",
      options: []
    )

    let chatCategory = UNNotificationCategory(
      identifier: "chat_messages",
      actions: [replyAction, markReadAction],
      intentIdentifiers: [],
      options: [.hiddenPreviewsShowTitle]
    )

    UNUserNotificationCenter.current().setNotificationCategories([chatCategory])
  }
}
