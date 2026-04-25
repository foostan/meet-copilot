// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MeetCopilot",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "MeetCopilotCore", targets: ["MeetCopilotCore"]),
        .library(name: "MeetCopilotLLM", targets: ["MeetCopilotLLM"]),
        .library(name: "MeetCopilotASR", targets: ["MeetCopilotASR"]),
        .library(name: "MeetCopilotCaption", targets: ["MeetCopilotCaption"]),
        .executable(name: "MeetCopilot", targets: ["MeetCopilotApp"]),
    ],
    targets: [
        .target(
            name: "MeetCopilotCore"
        ),
        .target(
            name: "MeetCopilotLLM",
            dependencies: ["MeetCopilotCore"]
        ),
        .target(
            name: "MeetCopilotASR",
            dependencies: ["MeetCopilotCore"]
        ),
        .target(
            name: "MeetCopilotCaption",
            dependencies: ["MeetCopilotCore", "MeetCopilotASR"]
        ),
        .executableTarget(
            name: "MeetCopilotApp",
            dependencies: [
                "MeetCopilotCore",
                "MeetCopilotLLM",
                "MeetCopilotASR",
                "MeetCopilotCaption",
            ]
        ),
        .testTarget(
            name: "MeetCopilotCoreTests",
            dependencies: ["MeetCopilotCore"]
        ),
        .testTarget(
            name: "MeetCopilotLLMTests",
            dependencies: ["MeetCopilotLLM"]
        ),
        .testTarget(
            name: "MeetCopilotCaptionTests",
            dependencies: ["MeetCopilotCaption"]
        ),
    ]
)
