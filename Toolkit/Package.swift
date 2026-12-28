// swift-tools-version:5.9
// SPDX-License-Identifier: GPL-3.0-or-later
// Adapted from Vorssaint 3.4.7, Copyright (C) 2026 Vorssaint. Changed for Notchito in December 2026.

import PackageDescription

let package = Package(
    name: "Toolkit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "Toolkit", targets: ["Toolkit"]),
        // Loaded by perl, never by the app: see NowPlayingBridge.
        .library(name: "NowPlayingAdapter", type: .dynamic, targets: ["NowPlayingAdapter"])
    ],
    targets: [
        .systemLibrary(name: "CoreAudioTapCompat"),
        .systemLibrary(name: "HIDEventSystem"),
        .systemLibrary(name: "VMStatisticsCompat"),
        .target(
            name: "RecorderGIFCodec",
            sources: ["RecorderGIFCodec.c", "vendor/cgif/cgif_raw.c"]
        ),
        .target(
            name: "Toolkit",
            dependencies: ["VMStatisticsCompat", "HIDEventSystem", "CoreAudioTapCompat", "RecorderGIFCodec"],
            resources: [.copy("Resources/agent-prices.json"), .copy("Resources/now-playing.pl"),
                        .copy("Resources/FinderNewFileTemplates")]
        ),
        .target(name: "NowPlayingAdapter")
    ]
)
