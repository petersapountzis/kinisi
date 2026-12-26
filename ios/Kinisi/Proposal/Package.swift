// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Proposal",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "Proposal", targets: ["Proposal"])],
    targets: [
        .target(name: "Proposal"),
        .testTarget(name: "ProposalTests", dependencies: ["Proposal"])
    ]
)
