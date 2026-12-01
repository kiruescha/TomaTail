// swift-tools-version:5.9
import PackageDescription

// Module layout
//  GeckoCore     – pure Swift. Math, movement, gait, behaviour, and the drawing
//                  description of the character. No AppKit, so it is unit-testable.
//  GeckoRender   – Core Graphics backend for GeckoCore's canvas protocol.
//  Gecko         – the menu bar app: overlay windows, frame clock, menu.
//  gecko-preview – command line tool that renders simulation frames to PNG,
//                  used to check the character design without a running overlay.
let package = Package(
    name: "Gecko",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Gecko", targets: ["Gecko"]),
        .executable(name: "gecko-preview", targets: ["gecko-preview"]),
    ],
    targets: [
        .target(name: "GeckoCore"),
        .target(name: "GeckoRender", dependencies: ["GeckoCore"]),
        .executableTarget(name: "Gecko", dependencies: ["GeckoCore", "GeckoRender"]),
        .executableTarget(name: "gecko-preview", dependencies: ["GeckoCore", "GeckoRender"]),
        .testTarget(name: "GeckoCoreTests", dependencies: ["GeckoCore"]),
    ]
)
