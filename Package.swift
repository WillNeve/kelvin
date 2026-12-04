// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Kelvin",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Kelvin", targets: ["Kelvin"]),
        .executable(name: "KelvinCameraExtension", targets: ["KelvinCameraExtension"]),
    ],
    targets: [
        // USB Video Class control transfers, talking to the camera without claiming it from macOS.
        .target(
            name: "CUVC",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]
        ),
        // Everything that can be tested without a camera: framing maths, the Core Image pipeline,
        // settings, and the constants the app and the camera extension must agree on.
        .target(name: "KelvinCore", dependencies: ["CUVC"]),
        // The app: capture, editing UI, and the client side of the virtual camera.
        .executableTarget(
            name: "Kelvin",
            dependencies: ["KelvinCore", "CUVC"],
            linkerSettings: [.linkedFramework("CoreMediaIO"), .linkedFramework("SystemExtensions")]
        ),
        // The CoreMediaIO camera extension that publishes "Kelvin Camera" to every app on the Mac.
        .executableTarget(
            name: "KelvinCameraExtension",
            dependencies: ["KelvinCore"],
            linkerSettings: [.linkedFramework("CoreMediaIO")]
        ),
        .testTarget(name: "KelvinCoreTests", dependencies: ["KelvinCore"]),
    ]
)
