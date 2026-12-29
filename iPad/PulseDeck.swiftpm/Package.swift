// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "PulseDeck",
    platforms: [.iOS("17.0")],
    products: [
        .iOSApplication(
            name: "PulseDeck", targets: ["AppModule"],
            bundleIdentifier: "local.pulsedeck.tablet", teamIdentifier: nil,
            displayVersion: "2.0", bundleVersion: "2",
            appIcon: .asset("AppIcon"), accentColor: .presetColor(.teal),
            supportedDeviceFamilies: [.pad],
            supportedInterfaceOrientations: [.portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight],
            additionalInfoPlistContentFilePath: "Info.plist")
    ],
    targets: [.executableTarget(name: "AppModule", path: "Sources", resources: [.process("Assets.xcassets")])]
)
