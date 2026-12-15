// swift-tools-version:5.7
// Нужен только чтобы открыть проект в Xcode (File → Open → эта папка). Для сборки приложения используй ./build.sh
import PackageDescription

let package = Package(
    name: "Tidy",
    platforms: [.macOS(.v13)],
    targets: [.executableTarget(name: "Tidy", path: "Sources/Tidy")]
)
