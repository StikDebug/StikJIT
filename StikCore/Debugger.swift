import Foundation
#if SWIFT_PACKAGE
import idevice
#else
@_implementationOnly import idevice
#endif

enum DebugTransport {
    struct Tunnel {
        let adapter: OpaquePointer
        let handshake: OpaquePointer

        func free() {
            rsd_handshake_free(handshake)
            adapter_free(adapter)
        }
    }

    static func openPairingFile(_ pairingFilePath: String) throws -> OpaquePointer {
        guard !pairingFilePath.isEmpty, FileManager.default.fileExists(atPath: pairingFilePath) else {
            throw StikJITError.pairingFile("not found at \(pairingFilePath)")
        }
        var handle: OpaquePointer?
        if let failure = pairingFilePath.withCString({ rp_pairing_file_read($0, &handle) }) {
            if let handle { rp_pairing_file_free(handle) }
            throw IdeviceFFI.consume(failure, fallback: "failed to read pairing file")
        }
        guard let handle else { throw StikJITError.pairingFile("unreadable at \(pairingFilePath)") }
        return handle
    }

    static func makeTunnel(pairingFilePath: String, address deviceAddress: String, port: UInt16) throws -> Tunnel {
        let pairing = try openPairingFile(pairingFilePath)
        defer { rp_pairing_file_free(pairing) }

        let address = try socketAddress(for: deviceAddress, port: port)
        return try openTunnel(address: address, hostname: "StikJIT", pairing: pairing)
    }

    static func socketAddress(for deviceAddress: String, port: UInt16) throws -> Data {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard deviceAddress.withCString({ inet_pton(AF_INET, $0, &address.sin_addr) }) == 1 else {
            throw StikJITError.device(code: -1, subCode: 0, message: "Failed to parse device IP address")
        }

        return withUnsafeBytes(of: address) { Data($0) }
    }

    static func openTunnel(address: Data, hostname: String, pairing: OpaquePointer) throws -> Tunnel {
        var storage = sockaddr_storage()
        guard !address.isEmpty, address.count <= MemoryLayout.size(ofValue: storage) else {
            throw StikJITError.device(code: -1, subCode: 0, message: "Invalid socket address")
        }
        withUnsafeMutableBytes(of: &storage) { _ = address.copyBytes(to: $0) }
        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        defer {
            if let handshake { rsd_handshake_free(handshake) }
            if let adapter { adapter_free(adapter) }
        }
        try IdeviceFFI.check("failed to create RSD tunnel") {
            hostname.withCString { hostname in
                withUnsafePointer(to: &storage) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        tunnel_create_rppairing(
                            sa, socklen_t(address.count),
                            hostname, pairing, nil, nil,
                            &adapter, &handshake)
                    }
                }
            }
        }
        guard let validAdapter = adapter, let validHandshake = handshake else {
            throw StikJITError.device(code: -1, subCode: 0, message: "RSD tunnel was created without valid handles")
        }
        adapter = nil
        handshake = nil
        return Tunnel(adapter: validAdapter, handshake: validHandshake)
    }

    static func withSession<T>(over tunnel: Tunnel,
                               _ body: (OpaquePointer, OpaquePointer) throws -> T) throws -> T {
        let adapter = tunnel.adapter
        let handshake = tunnel.handshake
        var server: OpaquePointer?
        var proxy: OpaquePointer?
        defer {
            if let proxy { debug_proxy_free(proxy) }
            if let server { remote_server_free(server) }
        }
        try IdeviceFFI.check("failed to connect remote server") {
            remote_server_connect_rsd(adapter, handshake, &server)
        }
        guard let server else { throw StikJITError.debugProxyUnavailable }
        try IdeviceFFI.check("failed to connect debug proxy") {
            debug_proxy_connect_rsd(adapter, handshake, &proxy)
        }
        guard let proxy else { throw StikJITError.debugProxyUnavailable }
        return try body(server, proxy)
    }

    static func startNoAckMode(over proxy: OpaquePointer, report: (Result<String?, Error>) -> Void) {
        func acknowledge() {
            if let error = debug_proxy_send_ack(proxy) {
                report(.failure(IdeviceFFI.consume(error, fallback: "Failed to acknowledge debugger")))
            }
        }
#if SWIFT_PACKAGE
        // StikDebug drains a second startup acknowledgement before negotiating no-ack mode.
        acknowledge()
#endif
        acknowledge()
        report(Result { try sendCommand("QStartNoAckMode", over: proxy) })
        debug_proxy_set_ack_mode(proxy, 0)
    }

    static func confirmsAttach(_ reply: String?) -> Bool {
        guard let reply else { return false }
        if reply == "OK" { return true }
        guard reply.first == "S" || reply.first == "T" else { return false }
        let signal = reply.dropFirst().prefix(2)
        return signal.utf8.count == 2 && signal.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    static func attach(pid: Int32, over proxy: OpaquePointer, report: (String?) -> Void = { _ in }) throws {
        guard pid > 0 else { throw StikJITError.deviceNotReady("Invalid process ID") }
        let response = try sendCommand("vAttach;\(String(pid, radix: 16))", over: proxy)
        report(response)
        guard confirmsAttach(response) else {
            throw StikJITError.deviceNotReady("Debugger attach was not confirmed (\(response ?? "<nil>"))")
        }
    }

    static func interrupt(over proxy: OpaquePointer) throws {
        var interrupt: UInt8 = 0x03
        defer { usleep(500) }
        try IdeviceFFI.check("Failed to interrupt target") {
            debug_proxy_send_raw(proxy, &interrupt, 1)
        }
    }

    static func detach(over proxy: OpaquePointer, report: (String?) -> Void = { _ in }) throws {
        let response = try sendCommand("D", over: proxy)
        report(response)
        guard response == "OK" else {
            throw StikJITError.deviceNotReady("Debugger detach was not confirmed (\(response ?? "<nil>"))")
        }
    }

    @discardableResult
    static func sendCommand(_ command: String, over debugProxy: OpaquePointer) throws -> String? {
        guard let handle = command.withCString({ debugserver_command_new($0, nil, 0) }) else {
            throw StikJITError.device(code: -1, subCode: 0, message: "Failed to create debugserver command: \(command)")
        }
        defer { debugserver_command_free(handle) }
        var response: UnsafeMutablePointer<CChar>?
        defer { if let response { idevice_string_free(response) } }
        try IdeviceFFI.check("debugserver command failed") {
            debug_proxy_send_command(debugProxy, handle, &response)
        }
        guard let response else { return nil }
        return String(cString: response)
    }

    private static let jitPageSize: UInt64 = 16384
    private static let jitPageCommandLength = 19
    private static let commandsPerBatch = 1024

    static func prepareMemoryRegion(_ address: UInt64, length: UInt64, over debugProxy: OpaquePointer) throws -> Int {
        guard length > 0 else { return 0 }
        let pageCount = Int((length - 1) / Self.jitPageSize + 1)

        var commands = [UInt8](repeating: 0, count: min(pageCount, commandsPerBatch) * jitPageCommandLength)
        for batchStart in stride(from: 0, to: pageCount, by: Self.commandsPerBatch) {
            let commandsInBatch = min(Self.commandsPerBatch, pageCount - batchStart)
            let start = address &+ UInt64(batchStart) * jitPageSize
            makeBlessCommands(startAddress: start, pageCount: commandsInBatch, into: &commands)
            try IdeviceFFI.check("debug_proxy_send_raw") {
                commands.withUnsafeBufferPointer { buffer in
                    debug_proxy_send_raw(debugProxy, buffer.baseAddress, UInt(commandsInBatch * jitPageCommandLength))
                }
            }
            for _ in 0..<commandsInBatch {
                var response: UnsafeMutablePointer<CChar>?
                defer { if let response { idevice_string_free(response) } }
                try IdeviceFFI.check("debug_proxy_read_response") {
                    debug_proxy_read_response(debugProxy, &response)
                }
            }
        }
        return pageCount
    }

    private static func makeBlessCommands(startAddress: UInt64, pageCount: Int, into buffer: inout [UInt8]) {
        for page in 0..<pageCount {
            let pageAddress = startAddress &+ UInt64(page) * jitPageSize
            let start = page * jitPageCommandLength

            buffer[start + 0] = UInt8(ascii: "$")
            buffer[start + 1] = UInt8(ascii: "M")
            writeHexAddress(pageAddress, into: &buffer, at: start + 2)
            buffer[start + 11] = UInt8(ascii: ",")
            buffer[start + 12] = UInt8(ascii: "1")
            buffer[start + 13] = UInt8(ascii: ":")
            buffer[start + 14] = UInt8(ascii: "6")
            buffer[start + 15] = UInt8(ascii: "9")
            buffer[start + 16] = UInt8(ascii: "#")
            writeChecksum(into: &buffer, bodyStart: start + 1, hashIndex: start + 16)
        }
    }

    private static func writeHexAddress(_ address: UInt64, into buffer: inout [UInt8], at index: Int) {
        for nibble in 0..<9 {
            let shift = UInt64((8 - nibble) * 4)
            buffer[index + nibble] = hexDigit(UInt8((address >> shift) & 0xf))
        }
    }

    private static func writeChecksum(into buffer: inout [UInt8], bodyStart: Int, hashIndex: Int) {
        var checksum: UInt8 = 0
        for index in bodyStart..<hashIndex {
            checksum &+= buffer[index]
        }
        buffer[hashIndex + 1] = hexDigit((checksum & 0xf0) >> 4)
        buffer[hashIndex + 2] = hexDigit(checksum & 0x0f)
    }

    private static func hexDigit(_ value: UInt8) -> UInt8 {
        value < 10 ? value + UInt8(ascii: "0") : value - 10 + UInt8(ascii: "a")
    }
}
