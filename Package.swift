// swift-tools-version:5.9
import PackageDescription

// Module layout
//  GeckoCore     – pure Swift. Math, movement, gait, behaviour, and the drawing
//                  description of the character. No AppKit, so it is unit-testable.
//  GeckoRender   – Core Graphics backend for GeckoCore's canvas protocol.
//  Gecko         – the menu bar app: overlay windows, frame clock, menu,
//                  updates through Sparkle.
//  gecko-preview – command line tool that renders simulation frames to PNG,
//                  used to check the character design without a running overlay.
let package = Package(
    name: "Gecko",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Gecko", targets: ["Gecko"]),
        .executable(name: "gecko-preview", targets: ["gecko-preview"]),
    ],
    dependencies: [
        // In-app updates ("Check for Updates…"), see docs/DEVELOPMENT.md › Updates.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.0"),
    ],
    targets: [
        .target(name: "GeckoCore"),
        .target(name: "GeckoRender", dependencies: ["GeckoCore"]),
        .executableTarget(
            name: "Gecko",
            dependencies: ["GeckoCore", "GeckoRender", .product(name: "Sparkle", package: "Sparkle")],
            // Sparkle.framework sits in Tomatail.app/Contents/Frameworks (make-app.sh copies it there).
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .executableTarget(name: "gecko-preview", dependencies: ["GeckoCore", "GeckoRender"]),
        .testTarget(name: "GeckoCoreTests", dependencies: ["GeckoCore"]),
    ]
)
