// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Taskaty",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "TaskatyCore",
            targets: ["TaskatyCore"]
        ),
        .executable(
            name: "Taskaty",
            targets: ["Taskaty"]
        )
    ],
    targets: [
        .target(
            name: "TaskatyCore",
            path: "Sources/TaskatyCore"
        ),
        .executableTarget(
            name: "Taskaty",
            dependencies: ["TaskatyCore"],
            path: "Sources/Taskaty"
        ),
        .testTarget(
            name: "TaskatyCoreTests",
            dependencies: ["TaskatyCore"],
            path: "Tests/TaskatyCoreTests"
        )
    ]
)
