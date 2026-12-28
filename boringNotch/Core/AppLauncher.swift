//
//  AppLauncher.swift
//  boringNotch
//
//  Where the app starts. Whatever has to happen before any setting is read goes here.
//

import SwiftUI

@main
enum AppLauncher {
    @MainActor
    static func main() {
        SandboxMigration.run()
        DynamicNotchApp.main()
    }
}
