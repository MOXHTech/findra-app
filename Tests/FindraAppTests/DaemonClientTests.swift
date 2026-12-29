import Darwin
import Foundation
import XCTest
@testable import FindraApp

final class DaemonClientTests: XCTestCase {
    func testStopMissingDaemonDoesNotSpawn() async throws {
        let supervisor = DaemonSupervisor()
        let path = "/tmp/findra-\(UUID().uuidString).sock"
        let client = SocketDaemonClient(socketPath: path, supervisor: supervisor)

        try await client.stopDaemon()

        let spawned = await supervisor.hasSpawnedRunningDaemon()
        XCTAssertFalse(spawned)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testStopRefusedConnectionDoesNotSpawn() async throws {
        let path = "/tmp/findra-\(UUID().uuidString).sock"
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        guard fd >= 0 else { return }
        defer {
            close(fd)
            try? FileManager.default.removeItem(atPath: path)
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        path.withCString { source in
            withUnsafeMutablePointer(to: &address.sun_path) {
                $0.withMemoryRebound(to: CChar.self, capacity: 104) {
                    _ = strncpy($0, source, 103)
                }
            }
        }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(result, 0)
        guard result == 0 else { return }
        let supervisor = DaemonSupervisor()
        let client = SocketDaemonClient(socketPath: path, supervisor: supervisor)

        try await client.stopDaemon()

        let spawned = await supervisor.hasSpawnedRunningDaemon()
        XCTAssertFalse(spawned)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
    }

    func testCancellingStatusUpdatesClosesBlockedSocketPromptly() async throws {
        let path = "/tmp/findra-\(UUID().uuidString).sock"
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(listener, 0)
        guard listener >= 0 else { return }
        defer {
            close(listener)
            try? FileManager.default.removeItem(atPath: path)
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        path.withCString { source in
            withUnsafeMutablePointer(to: &address.sun_path) {
                $0.withMemoryRebound(to: CChar.self, capacity: 104) {
                    _ = strncpy($0, source, 103)
                }
            }
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        guard bound == 0 else { return }
        XCTAssertEqual(listen(listener, 1), 0)
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        XCTAssertEqual(setsockopt(listener, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)), 0)
        let subscribed = expectation(description: "subscription request received")
        let disconnected = expectation(description: "cancelled client closed the connection")
        DispatchQueue(label: "findra-test-server").async {
            let peer = accept(listener, nil, nil)
            guard peer >= 0 else {
                XCTFail("could not accept subscription")
                return
            }
            defer { close(peer) }
            var interval = timeval(tv_sec: 3, tv_usec: 0)
            _ = setsockopt(peer, SOL_SOCKET, SO_RCVTIMEO, &interval, socklen_t(MemoryLayout<timeval>.size))
            var buffer = [UInt8](repeating: 0, count: 1024)
            guard Darwin.read(peer, &buffer, buffer.count) > 0 else {
                XCTFail("missing subscription request")
                return
            }
            subscribed.fulfill()
            var count: Int
            repeat {
                count = Darwin.read(peer, &buffer, buffer.count)
            } while count > 0
            XCTAssertEqual(count, 0, "cancellation should close the socket before its timeout")
            disconnected.fulfill()
        }
        let client = SocketDaemonClient(socketPath: path, supervisor: DaemonSupervisor())
        let consumer = Task {
            do {
                for try await _ in client.statusUpdates() {}
            } catch {}
        }
        defer { consumer.cancel() }
        await fulfillment(of: [subscribed], timeout: 2)
        consumer.cancel()
        await fulfillment(of: [disconnected], timeout: 0.5)
        await consumer.value
    }

    func testBigEndianHeaderDecodesUnalignedSlice() {
        let data = Data([0xff, 0x12, 0x34, 0x56, 0x78])
        XCTAssertEqual(UInt32(bigEndianBytes: data.dropFirst(1)), 0x12345678)

        let storage = Data([0xff, 0x12, 0x34, 0x56, 0x78] + Array(repeating: 0, count: 32))
        let header = storage.dropFirst(1).prefix(4)
        header.withUnsafeBytes {
            XCTAssertNotEqual(Int(bitPattern: $0.baseAddress!) % MemoryLayout<UInt32>.alignment, 0)
        }
        XCTAssertEqual(UInt32(bigEndianBytes: header), 0x12345678)
    }
}
