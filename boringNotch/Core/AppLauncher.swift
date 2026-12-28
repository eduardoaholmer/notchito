//
//  AppLauncher.swift
//  boringNotch
//
//  Where the app starts. Whatever has to happen before any setting is read goes here.
//

import SwiftUI
import Toolkit

@main
enum AppLauncher {
    @MainActor
    static func main() {
        SandboxMigration.run()
        Toolkit.prepare()
        DynamicNotchApp.main()
    }
}
