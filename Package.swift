// swift-tools-version:5.9
import PackageDescription

// Ядро (RaskladkaCore) не зависит от macOS и собирается/тестируется и в Linux.
// Само приложение (Raskladka) — только на macOS.
var targets: [Target] = [
    .target(name: "RaskladkaCore", path: "Sources/RaskladkaCore"),
    .testTarget(
        name: "RaskladkaCoreTests",
        dependencies: ["RaskladkaCore"],
        path: "Tests/RaskladkaCoreTests",
        exclude: ["Fixtures"]
    ),
]

#if os(macOS)
targets.append(
    .executableTarget(
        name: "Raskladka",
        dependencies: ["RaskladkaCore"],
        path: "Sources/Raskladka",
        linkerSettings: [
            .linkedFramework("AppKit"),
            .linkedFramework("Carbon"),
            .linkedFramework("ServiceManagement"),
        ]
    )
)
#endif

let package = Package(
    name: "Raskladka",
    platforms: [.macOS(.v13)],
    targets: targets
)
