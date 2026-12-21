// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "gamma-skydive",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "gamma-skydive", targets: ["GammaSkydiveCLI"]),
        .executable(name: "gamma-skydive-shell", targets: ["GammaSkydiveShell"]),
        .executable(name: "self-check", targets: ["SelfCheck"]),
    ],
    targets: [
        .target(name: "GammaSkydiveCore"),
        .target(
            name: "GammaSkydivePlatform",
            dependencies: ["GammaSkydiveCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("ImageIO"),
                .linkedFramework("ScreenCaptureKit"),
            ]
        ),
        .target(name: "GammaSkydiveTransport", dependencies: ["GammaSkydiveCore"]),
        .executableTarget(
            name: "GammaSkydiveCLI",
            dependencies: ["GammaSkydiveCore", "GammaSkydivePlatform", "GammaSkydiveTransport"]
        ),
        .executableTarget(
            name: "GammaSkydiveShell",
            dependencies: ["GammaSkydiveCore", "GammaSkydivePlatform", "GammaSkydiveTransport"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
            ]
        ),
        .executableTarget(name: "SelfCheck", dependencies: ["GammaSkydiveCore"]),
    ]
)
