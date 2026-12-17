import Foundation
import WidgetKit

// The now-playing widget kept current with the app closed (warden #74; Richard's ruling 12-02: "The Mac pushes now playing
// to the widget when the app is closed"). The widget's WidgetKit push token goes to the Mac's bridge (POST
// /api/lastfm/widget-token, the address the app already uses); the bridge watches his Last.fm now playing and sends an
// APNs "widgets" push (topic <bundle id>.push-type.widgets) when it changes; WidgetKit then reloads the "now" timeline,
// which reads Last.fm's now playing. Needs the Push Notifications capability on the app's identifier: without it there
// is no token and nothing is sent.
enum WidgetPush {
    @MainActor static func register() async {
        guard !LastFM.shared.mock, let info = await WidgetCenter.shared.currentPushInfo else { return }
        let hex = info.token.map { String(format: "%02x", $0) }.joined()
        guard hex != UserDefaults.standard.string(forKey: "widgetPushToken") || Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "widgetPushSent") > 86400,
              let url = bridge else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["token": hex, "topic": (Bundle.main.bundleIdentifier ?? "") + ".push-type.widgets",
                                                                    "user": LastFM.shared.user])
        req.timeoutInterval = 15
        if let (_, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 {
            UserDefaults.standard.set(hex, forKey: "widgetPushToken")
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "widgetPushSent")
        }
    }
    private static var bridge: URL? {
        var a = (UserDefaults.standard.string(forKey: "address") ?? "").trimmingCharacters(in: .whitespaces)
        if a.isEmpty { a = (Bundle.main.object(forInfoDictionaryKey: "DefaultAddress") as? String ?? "").trimmingCharacters(in: .whitespaces) }
        guard !a.isEmpty else { return nil }
        if !a.contains("://") { a = "https://" + a }
        while a.hasSuffix("/") { a.removeLast() }
        return URL(string: a + "/api/lastfm/widget-token")
    }
}
