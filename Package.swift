// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SeaSaltBackground",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "SaltCore",
            cxxSettings: [.headerSearchPath("../../vendor/metal-cpp")],
            linkerSettings: [.linkedFramework("Metal"), .linkedFramework("QuartzCore"), .linkedFramework("Foundation")]
        ),
        .executableTarget(name: "SeaSaltBackground", dependencies: ["SaltCore"],
                          swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]),
        .testTarget(name: "SeaSaltTests", dependencies: ["SaltCore", "SeaSaltBackground"]),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx20
)
