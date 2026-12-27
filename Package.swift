// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "EnglishLex", platforms: [.macOS(.v14), .iOS(.v17)],
  dependencies: [
    .package(url: "https://github.com/open-spaced-repetition/swift-fsrs.git", exact: "6.0.0"),
    .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.19"),
  ],
  targets: [
    .target(
      name: "Lex", dependencies: [.product(name: "FSRS", package: "swift-fsrs"), "ZIPFoundation"],
      path: "packages"),
    .testTarget(
      name: "LexTests", dependencies: ["Lex"], path: "tests", exclude: ["test_content.py"]),
  ])
