import Foundation
import idevice

final class DebugHeartbeat {
    private let ready = DispatchSemaphore(value: 0)
    private let stop = DispatchSemaphore(value: 0)
    private let finished = DispatchSemaphore(value: 0)
    private static let longestInterval: UInt64 = 3

    private let tunnel: DebugTransport.Tunnel

    init(owning tunnel: DebugTransport.Tunnel) {
        self.tunnel = tunnel
    }

    deinit {
        tunnel.free()
    }

    func during<T>(log: @escaping (String) -> Void, _ body: () throws -> T) rethrows -> T {
        DispatchQueue.global(qos: .utility).async { [self] in
            defer { finished.signal() }
            do {
                try serve(adapter: tunnel.adapter, handshake: tunnel.handshake, log: log)
            } catch {
                log("Warning: failed to start debug heartbeat keepalive: \(error.localizedDescription)")
                ready.signal()
            }
        }
        let started = ready.wait(timeout: .now() + .seconds(3)) == .success
        if !started {
            stop.signal()
            log("Debug heartbeat startup timed out. Continuing the script without keepalive.")
        }
        defer {
            if started {
                stop.signal()
                if finished.wait(timeout: .now() + .seconds(Int(Self.longestInterval) + 1)) == .timedOut {
                    log("Debug heartbeat shutdown timed out. The worker retains the tunnel until cleanup finishes.")
                }
            }
        }
        return try body()
    }

    private func serve(adapter: OpaquePointer, handshake: OpaquePointer, log: (String) -> Void) throws {
        guard stop.wait(timeout: .now()) == .timedOut else { return }
        var client: OpaquePointer?
        defer { if let client { heartbeat_client_free(client) } }
        try IdeviceFFI.check("Failed to connect debug heartbeat") {
            heartbeat_connect_rsd(adapter, handshake, &client)
        }
        guard let client else { throw StikJITError.deviceNotReady("Heartbeat client was not created") }
        guard stop.wait(timeout: .now()) == .timedOut else { return }
        log("Debug heartbeat keepalive started")
        defer { log("Debug heartbeat keepalive stopped") }
        ready.signal()

        var interval: UInt64 = 2
        while stop.wait(timeout: .now()) == .timedOut {
            var suggested: UInt64 = 0
            if let failure = heartbeat_get_marco(client, interval, &suggested) {
                let error = IdeviceFFI.consume(failure, fallback: "Debug heartbeat failed")
                let message = error.localizedDescription
                if message.contains("HeartbeatSleepyTime") {
                    log("Debug heartbeat stopped: device entered SleepyTime")
                    return
                }
                if !message.contains("HeartbeatTimeout") { log("Debug heartbeat warning: \(message)") }
                interval = 2
                continue
            }

            if stop.wait(timeout: .now()) == .success { break }
            if let failure = heartbeat_send_polo(client) {
                let error = IdeviceFFI.consume(failure, fallback: "Failed to reply to heartbeat")
                log("Debug heartbeat warning: \(error.localizedDescription)")
                interval = 2
            } else {
                interval = min(max(suggested, 1), Self.longestInterval)
            }
        }
    }
}
