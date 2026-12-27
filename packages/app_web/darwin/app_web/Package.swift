// swift-tools-version: 5.9
// SPDX-License-Identifier: AGPL-3.0-or-later
import PackageDescription

let package = Package(
  name: "app_web",
  platforms: [.iOS("15.0"), .macOS("12.0")],
  products: [.library(name: "app-web", targets: ["app_web"])],
  dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
  targets: [
    .target(
      name: "app_web",
      dependencies: [.product(name: "FlutterFramework", package: "FlutterFramework")])
  ]
)
