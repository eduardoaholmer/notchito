//
//  NotchitoPhoneApp.swift
//  NotchitoPhone
//

import SwiftUI

@main
struct NotchitoPhoneApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .onChange(of: phase, initial: true) { _, phase in
                    switch phase {
                    case .active: PhoneModel.shared.becameActive()
                    case .background: PhoneModel.shared.wentAway()
                    default: break
                    }
                }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Apple Health only delivers in the background to queries made as soon as the app starts.
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        PhoneModel.shared.start()
        return true
    }
}
