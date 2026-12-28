// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Notchito contributors

import Foundation

/// Where the pieces that read the system's player are. Only a program of
/// Apple's own may ask, so perl loads the library and answers for it.
enum NowPlayingBridge {
    /// The script and the library, ready to hand to perl.
    static let arguments: [String]? = {
        guard let script = Bundle.module.url(forResource: "now-playing", withExtension: "pl"),
              let frameworks = Bundle.main.privateFrameworksURL else { return nil }
        let library = frameworks.appendingPathComponent("NowPlayingAdapter.framework/NowPlayingAdapter")
        guard FileManager.default.fileExists(atPath: library.path) else { return nil }
        return [script.path, library.path]
    }()
}
