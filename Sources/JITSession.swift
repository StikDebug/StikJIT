import Foundation

final class JITSession {

    private let pairingFilePath: String
    private let configuration: StikJIT.Configuration

    init(pairingFilePath: String, configuration: StikJIT.Configuration) {
        self.pairingFilePath = pairingFilePath
        self.configuration = configuration
    }

    func enableJIT(targetPID: Int32,
                   script: StikJIT.Script,
                   forceScript: Bool,
                   txmPresence: TXMPresence,
                   progress: @escaping (String) -> Void) throws {
        let tunnel = try DebugTransport.makeTunnel(pairingFilePath: pairingFilePath, address: configuration.deviceAddress, port: configuration.rsdPort)
        defer { tunnel.free() }

        try DebugTransport.withSession(over: tunnel) { _, debugProxy in
            DebugTransport.startNoAckMode(over: debugProxy) { _ in }

            switch (forceScript, txmPresence) {
            case (true, _), (false, .present):
                let runner = ScriptRunner(targetPID: targetPID, debugProxy: debugProxy, script: script, progress: progress)
                try runner.run()
            case (false, .absent):
                try attachWithoutScript(targetPID: targetPID, debugProxy: debugProxy, progress: progress)
            case (false, .unknown):
                throw StikJITError.txmDetectionUnavailable
            }
        }
    }

    private func attachWithoutScript(targetPID: Int32, debugProxy: OpaquePointer, progress: (String) -> Void) throws {
        progress("Attaching to pid \(targetPID). TXM is not present, so the attach alone enables JIT and the script is skipped.")
        try DebugTransport.attach(pid: targetPID, over: debugProxy)
        try DebugTransport.detach(over: debugProxy)
        progress("JIT enabled (debugger attached and detached).")
    }
}
