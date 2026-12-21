//
//  NotificationService.swift
//  NotificationServiceExtension
//
//  Created by Andrew Balmer on 1/20/26.
//

import KlaviyoSwiftExtension
import UserNotifications

// Mobile Inbox only: link KlaviyoInboxExtension to this target when the app sets
// KLAVIYO_INCLUDE_INBOX=true. Without inbox, remove it from the target, along with
// this import and the capture call in didReceive.
#if canImport(KlaviyoInboxExtension)
import KlaviyoInboxExtension
#endif

class NotificationService: UNNotificationServiceExtension {
    var request: UNNotificationRequest!
    var contentHandler: ((UNNotificationContent) -> Void)?
    var bestAttemptContent: UNMutableNotificationContent?
    
    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        // Track any custom key-value pairs sent in the push so the Test App can display them
        storeCustomValues(from: request.content.userInfo)
        
        self.request = request
        self.contentHandler = contentHandler
        bestAttemptContent = (request.content.mutableCopy() as? UNMutableNotificationContent)
        
        if let bestAttemptContent {
            // Optional Mobile Inbox: capture the push first, then continue with rich push handling.
            // Capture waits at most one second and never throws, so it cannot block the notification.
            let userInfo = request.content.userInfo
            Task {
                #if canImport(KlaviyoInboxExtension)
                await KlaviyoInboxExtensionSDK.capture(userInfo: userInfo)
                #endif
                // Let Klaviyo handle the notification content modification
                // This handles:
                // - Rich media (images) attached to push notifications
                // - Badge count management (increment/set based on payload)
                KlaviyoExtensionSDK.handleNotificationServiceDidReceivedRequest(
                    request: request,
                    bestAttemptContent: bestAttemptContent,
                    contentHandler: contentHandler
                )
            }
        } else {
            // If we can't create mutable content, deliver the original notification immediately
            contentHandler(request.content)
        }
    }
    
    override func serviceExtensionTimeWillExpire() {
        // Called just before the extension will be terminated by the system.
        // Use this as an opportunity to deliver your "best attempt" at modified content,
        // otherwise the original push payload will be used.
        if let contentHandler, let bestAttemptContent {
            KlaviyoExtensionSDK.handleNotificationServiceExtensionTimeWillExpireRequest(
                request: request,
                bestAttemptContent: bestAttemptContent,
                contentHandler: contentHandler
            )
        } else if let contentHandler {
            // If we don't have modified content, deliver the original notification
            contentHandler(request.content)
        }
    }
    
    private func storeCustomValues(from userInfo: [AnyHashable: Any]) {
        guard let appGroup = Bundle.main.object(forInfoDictionaryKey: "klaviyo_app_group") as? String,
              let userDefaults = UserDefaults(suiteName: appGroup) else { return }
        if let kvPairs = userInfo["key_value_pairs"] as? [String: Any] {
            var result = ""
            for (name, value) in kvPairs {
                result += "Key: \(name), Value: \(value)\n"
            }
            userDefaults.set(result, forKey: "key_value_pairs")
        }
    }
}
