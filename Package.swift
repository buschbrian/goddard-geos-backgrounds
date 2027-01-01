// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SeaSaltBackground",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "SaltCore",
            // Swift's release builds make C++ small, at half the speed.
            cxxSettings: [.headerSearchPath("../../vendor/metal-cpp"), .unsafeFlags(["-O2"], .when(configuration: .release))],
            linkerSettings: [.linkedLibrary("z"), .linkedFramework("Metal"), .linkedFramework("QuartzCore"), .linkedFramework("Foundation")]
        ),
        .executableTarget(name: "SeaSaltBackground", dependencies: ["SaltCore"],
                          swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]),
        .testTarget(name: "SeaSaltTests", dependencies: ["SaltCore", "SeaSaltBackground"]),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx20
)
