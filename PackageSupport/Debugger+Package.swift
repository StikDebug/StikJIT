import Foundation
import idevice
import JavaScriptCore

public enum Debugger {
    public static func consumeError(_ pointer: UnsafeMutablePointer<IdeviceFfiError>?,
                                    fallback: String) -> (code: Int, message: String) {
        let error = IdeviceFFI.consume(pointer, fallback: fallback)
        guard case let .device(code, _, message) = error else { return (-1, fallback) }
        return (Int(code), message)
    }

    public static func discoverPort(timeout: TimeInterval) -> UInt16? {
        RemotePairingPortResolver.discover(timeout: timeout)
    }

    public static func openPairingFile(_ path: String) throws -> OpaquePointer {
        try DebugTransport.openPairingFile(path)
    }

    public static func socketAddress(for address: String, port: UInt16) throws -> Data {
        try DebugTransport.socketAddress(for: address, port: port)
    }

    public static func createTunnel(address: Data, hostname: String, pairing: OpaquePointer) throws
        -> (adapter: OpaquePointer, handshake: OpaquePointer) {
        let tunnel = try DebugTransport.openTunnel(address: address, hostname: hostname, pairing: pairing)
        return (tunnel.adapter, tunnel.handshake)
    }

    /// Takes ownership of both handles, including on failure.
    public static func withSession<T>(owningAdapter adapter: OpaquePointer, handshake: OpaquePointer,
                                      keepAlive: Bool, log: @escaping (String) -> Void,
                                      _ body: (OpaquePointer, OpaquePointer) throws -> T) throws -> T {
        let tunnel = DebugTransport.Tunnel(adapter: adapter, handshake: handshake)
        let heartbeat = DebugHeartbeat(owning: tunnel)
        defer { withExtendedLifetime(heartbeat) {} }
        return try DebugTransport.withSession(over: tunnel) { server, proxy in
            if keepAlive {
                return try heartbeat.during(log: log) { try body(server, proxy) }
            }
            return try body(server, proxy)
        }
    }

    public static func startNoAckMode(over proxy: OpaquePointer, report: (Result<String?, Error>) -> Void) {
        DebugTransport.startNoAckMode(over: proxy, report: report)
    }

    public static func confirmsAttach(_ response: String?) -> Bool {
        DebugTransport.confirmsAttach(response)
    }

    public static func attach(pid: Int32, over proxy: OpaquePointer, report: (String?) -> Void) throws {
        try DebugTransport.attach(pid: pid, over: proxy, report: report)
    }

    public static func interrupt(over proxy: OpaquePointer) throws {
        try DebugTransport.interrupt(over: proxy)
    }

    public static func detach(over proxy: OpaquePointer, report: (String?) -> Void) throws {
        try DebugTransport.detach(over: proxy, report: report)
    }

    public static func sendCommand(_ command: String, over proxy: OpaquePointer) throws -> String? {
        try DebugTransport.sendCommand(command, over: proxy)
    }

    public static func prepareMemoryRegion(_ address: UInt64, length: UInt64, over proxy: OpaquePointer) throws {
        _ = try DebugTransport.prepareMemoryRegion(address, length: length, over: proxy)
    }

    public static func installBindings(in context: JSContext,
                                       pid: @escaping @convention(block) () -> Int,
                                       send: @escaping @convention(block) (String?) -> String?,
                                       prepare: @escaping @convention(block) (UInt64, UInt64) -> String,
                                       hasTXM: @escaping @convention(block) () -> Bool,
                                       log: @escaping @convention(block) (JSValue?) -> Void) {
        ScriptBindings.install(in: context, pid: pid, send: send, prepare: prepare, hasTXM: hasTXM, log: log)
    }

    public static func scriptURL(named name: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: "js")
    }
}
