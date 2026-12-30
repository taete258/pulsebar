// swift-tools-version: 6.0
import PackageDescription
import Foundation

let cltTestingPlugin = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
let testSwiftSettings: [SwiftSetting] = FileManager.default.fileExists(atPath: cltTestingPlugin)
    ? [.unsafeFlags(["-Xfrontend", "-load-plugin-library", "-Xfrontend", cltTestingPlugin])]
    : []

let package = Package(
    name: "PulseBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PulseBarCore", targets: ["PulseBarCore"]),
        .executable(name: "PulseBar", targets: ["PulseBarApp"])
    ],
    dependencies: [
        // Intentionally zero third-party dependencies to eliminate supply-chain risk
        // and keep binary disk size (~2 MB) and RAM footprint minimal.
    ],
    targets: [
        .target(
            name: "CSysBridge",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-Wall", "-Wextra", "-Wconversion"])
            ]
        ),
        .target(
            name: "PulseBarCore",
            dependencies: ["CSysBridge"],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("CoreWLAN")
            ]
        ),
        .executableTarget(
            name: "PulseBarApp",
            dependencies: ["PulseBarCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("EventKit"),
                .linkedFramework("Security"),
                .linkedFramework("LocalAuthentication")
            ]
        ),
        .testTarget(
            name: "PulseBarCoreTests",
            dependencies: ["PulseBarCore"],
            swiftSettings: testSwiftSettings
        )
    ]
)
