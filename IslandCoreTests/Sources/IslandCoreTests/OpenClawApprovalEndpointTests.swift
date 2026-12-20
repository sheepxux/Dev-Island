import Darwin
import Foundation
import XCTest
@testable import IslandCore

final class OpenClawApprovalEndpointTests: XCTestCase {
    func testProfileAliasSupportsDestinationLongerThanUnixSocketAddress() throws {
        let fixture = try ApprovalEndpointPathFixture()
        defer { fixture.remove() }
        let address = sockaddr_un()
        XCTAssertGreaterThan(fixture.profile.appendingPathComponent("hooks/dev-island/runtime/approvals.sock").path.utf8.count,
                             MemoryLayout.size(ofValue: address.sun_path))
        XCTAssertLessThan(fixture.socketURL.path.utf8.count, MemoryLayout.size(ofValue: address.sun_path))
        XCTAssertEqual(try OpenClawApprovalEndpoint.inspect(home: fixture.home, expectedFiles: fixture.expectedFiles).count, 6)
    }

    func testProfileAliasDoesNotPermitLinkedPrivateChildrenOrSocket() throws {
        for relative in ["hooks", "hooks/dev-island", "hooks/dev-island/runtime",
                         "hooks/dev-island/runtime/approvals.sock", "hooks/dev-island/fixture.mjs"] {
            let fixture = try ApprovalEndpointPathFixture()
            defer { fixture.remove() }
            let child = fixture.profile.appendingPathComponent(relative)
            let moved = child.appendingPathExtension("original")
            try FileManager.default.moveItem(at: child, to: moved)
            try FileManager.default.createSymbolicLink(at: child, withDestinationURL: moved)
            XCTAssertThrowsError(try OpenClawApprovalEndpoint.inspect(home: fixture.home, expectedFiles: fixture.expectedFiles), relative)
        }
    }

    func testProfileAliasStillRequiresPrivateDestinationDirectoriesAndFiles() throws {
        for relative in ["", "hooks", "hooks/dev-island", "hooks/dev-island/runtime",
                         "hooks/dev-island/runtime/approvals.sock", "hooks/dev-island/fixture.mjs"] {
            let fixture = try ApprovalEndpointPathFixture()
            defer { fixture.remove() }
            let child = relative.isEmpty ? fixture.profile : fixture.profile.appendingPathComponent(relative)
            XCTAssertEqual(chmod(child.path, 0o755), 0)
            XCTAssertThrowsError(try OpenClawApprovalEndpoint.inspect(home: fixture.home, expectedFiles: fixture.expectedFiles), relative)
        }
    }

    func testDanglingAndCyclicProfileAliasesAreRejected() throws {
        for cycle in [false, true] {
            let fixture = try ApprovalEndpointPathFixture()
            defer { fixture.remove() }
            let destination = cycle ? fixture.alias : fixture.home.appendingPathComponent("missing-profile")
            try fixture.retarget(to: destination)
            XCTAssertThrowsError(try OpenClawApprovalEndpoint.inspect(home: fixture.home, expectedFiles: fixture.expectedFiles))
        }
    }

    func testReplacingAliasToSameDestinationChangesConnectionIdentity() throws {
        let fixture = try ApprovalEndpointPathFixture()
        defer { fixture.remove() }
        let before = try OpenClawApprovalEndpoint.inspect(home: fixture.home, expectedFiles: fixture.expectedFiles)
        try fixture.retarget(to: fixture.profile)
        XCTAssertNotEqual(try OpenClawApprovalEndpoint.inspect(home: fixture.home, expectedFiles: fixture.expectedFiles), before)
    }

    func testProfileVolumeCheckUsesOpenedTargetAndRejectsNoownersOrNonlocalMounts() throws {
        let fixture = try ApprovalEndpointPathFixture()
        defer { fixture.remove() }
        var expected = stat()
        XCTAssertEqual(lstat(fixture.profile.path, &expected), 0)
        for flags in [UInt32(MNT_LOCAL), UInt32(MNT_LOCAL | MNT_IGNORE_OWNERSHIP), UInt32(0)] {
            var checked = false
            let inspect = {
                try OpenClawApprovalEndpoint.inspect(home: fixture.home, expectedFiles: fixture.expectedFiles,
                                                     profileMountFlags: { descriptor in
                    var opened = stat()
                    XCTAssertEqual(fstat(descriptor, &opened), 0)
                    XCTAssertEqual(OpenClawApprovalEndpoint.Identity(opened), OpenClawApprovalEndpoint.Identity(expected))
                    checked = true
                    return flags
                })
            }
            if flags == UInt32(MNT_LOCAL) { XCTAssertEqual(try inspect().count, 6) }
            else { XCTAssertThrowsError(try inspect()) }
            XCTAssertTrue(checked)
        }
        XCTAssertThrowsError(try OpenClawApprovalEndpoint.inspect(home: fixture.home, expectedFiles: fixture.expectedFiles,
                                                                profileMountFlags: { _ in throw OpenClawApprovalFailure.unavailable }))
    }

    func testRetargetedProfileRevokesOldSocketBeforeWriting() async throws {
        let fixture = try ApprovalEndpointPathFixture(), replacement = try ApprovalEndpointPathFixture()
        defer { fixture.remove(); replacement.remove() }
        let home = fixture.home
        let identity = try OpenClawApprovalEndpoint.inspect(home: home, expectedFiles: [:])
        var descriptors: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else {
            throw OpenClawApprovalFailure.unavailable
        }
        defer { Darwin.close(descriptors[1]) }
        let connection = try OpenClawApprovalSocket(descriptor: descriptors[0], peerPID: getpid(), verify: {
            guard try OpenClawApprovalEndpoint.inspect(home: home, expectedFiles: [:]) == identity else {
                throw OpenClawApprovalFailure.unavailable
            }
        })
        let permit = OpenClawApprovalPermit()
        try fixture.retarget(to: replacement.profile)
        XCTAssertNotEqual(try OpenClawApprovalEndpoint.inspect(home: home, expectedFiles: [:]), identity)
        do {
            try await connection.write(Data(#"{"type":"decision"}"#.utf8), permit: permit)
            XCTFail("A connection to the old profile must not send a decision after the alias changes")
        } catch {}
        XCTAssertThrowsError(try permit.check())
        await connection.close()
        var byte: UInt8 = 0
        XCTAssertLessThanOrEqual(recv(descriptors[1], &byte, 1, MSG_DONTWAIT), 0)
    }
}

private struct ApprovalEndpointPathFixture {
    let home: URL
    let profile: URL
    let socketDescriptor: Int32
    let expectedFiles = ["fixture.mjs": Data("fixture-owned".utf8)]
    var alias: URL { home.appendingPathComponent(".openclaw") }
    var socketURL: URL { alias.appendingPathComponent("hooks/dev-island/runtime/approvals.sock") }

    init() throws {
        let manager = FileManager.default
        home = URL(fileURLWithPath: "/tmp/oc-" + UUID().uuidString.prefix(8))
        profile = home.appendingPathComponent("external-profile-" + String(repeating: "x", count: 120))
        socketDescriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketDescriptor >= 0 else { throw OpenClawApprovalFailure.unavailable }
        do {
            try manager.createDirectory(at: profile.appendingPathComponent("hooks/dev-island/runtime"),
                                        withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try manager.createSymbolicLink(at: alias, withDestinationURL: profile)
            for (name, bytes) in expectedFiles {
                let file = profile.appendingPathComponent("hooks/dev-island").appendingPathComponent(name)
                try bytes.write(to: file)
                guard chmod(file.path, 0o600) == 0 else { throw OpenClawApprovalFailure.unavailable }
            }
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
            let bytes = Array(socketURL.path.utf8) + [0]
            guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
                throw OpenClawApprovalFailure.unsupported
            }
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(socketDescriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard bound == 0, chmod(socketURL.path, 0o600) == 0 else { throw OpenClawApprovalFailure.unavailable }
        } catch {
            Darwin.close(socketDescriptor)
            try? manager.removeItem(at: home)
            throw error
        }
    }

    func retarget(to destination: URL) throws {
        try FileManager.default.moveItem(at: alias, to: home.appendingPathComponent("previous-profile-alias"))
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: destination)
    }

    func remove() {
        Darwin.close(socketDescriptor)
        try? FileManager.default.removeItem(at: home)
    }
}
