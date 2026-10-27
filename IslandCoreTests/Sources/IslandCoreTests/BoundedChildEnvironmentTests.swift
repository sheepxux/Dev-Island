import Foundation
import XCTest
@testable import IslandCore

final class BoundedChildEnvironmentTests: XCTestCase {
    func testLongInputNeedsAnExplicitBoundedAllowance() throws {
        let value = String(repeating: "x", count: 5_000)
        let executable = URL(fileURLWithPath: "/usr/bin/printenv")
        XCTAssertNil(BoundedChildProcess.run(executableURL: executable, arguments: ["VALUE"],
            environment: ["VALUE": value], outputLimit: 6_000, timeout: 2))
        let result = try XCTUnwrap(BoundedChildProcess.run(executableURL: executable, arguments: ["VALUE"],
            environment: ["VALUE": value], outputLimit: 6_000, timeout: 2,
            maximumEnvironmentValueBytes: 8_192))
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(String(data: result.output, encoding: .utf8), value + "\n")
    }

    func testEnvironmentTotalAndPerValueBoundsCannotBeExpandedPastLimit() {
        let executable = URL(fileURLWithPath: "/usr/bin/true")
        XCTAssertNil(BoundedChildProcess.run(executableURL: executable, arguments: [],
            environment: [:], outputLimit: 128, timeout: 2, maximumEnvironmentValueBytes: 65_537))
        let values = Dictionary(uniqueKeysWithValues: (0..<5).map {
            ("VALUE_\($0)", String(repeating: "x", count: 65_536))
        })
        XCTAssertNil(BoundedChildProcess.run(executableURL: executable, arguments: [],
            environment: values, outputLimit: 128, timeout: 2, maximumEnvironmentValueBytes: 65_536))
    }
}
