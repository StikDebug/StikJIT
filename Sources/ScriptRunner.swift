import Foundation
import JavaScriptCore

final class ScriptRunner {

    private let targetPID: Int32
    private let debugProxy: OpaquePointer
    private let script: StikJIT.Script
    private let progress: (String) -> Void
    private var context: JSContext?
    private var executionError: StikJITError?
    private var pendingScriptDetach = false

    init(targetPID: Int32, debugProxy: OpaquePointer, script: StikJIT.Script, progress: @escaping (String) -> Void) {
        self.targetPID = targetPID
        self.debugProxy = debugProxy
        self.script = script
        self.progress = progress
    }

    func run() throws {
        let source = try BundledScript.source(for: script)

        guard let context = JSContext() else { throw StikJITError.scriptUnavailable }
        self.context = context

        context.exceptionHandler = { [weak self] _, value in
            let detail = value?.toString() ?? "unknown JavaScript exception"
            self?.recordExecutionError(StikJITError.scriptExecution(detail))
        }

        let getPID: @convention(block) () -> Int = { [targetPID] in Int(targetPID) }
        let send: @convention(block) (String?) -> String? = { [weak self] command in
            guard let self, let command else { return "" }
            return self.sendCommand(command) ?? ""
        }
        let prepare: @convention(block) (UInt64, UInt64) -> String = { [weak self] address, length in
            guard let self else { return "" }
            return self.prepareMemoryRegion(address, length: length) ?? ""
        }
        let log: @convention(block) (JSValue?) -> Void = { [weak self] value in
            self?.progress(value?.toString() ?? "")
        }

        let hasTXM: @convention(block) () -> Bool = { StikJIT.isTXMPresent == true }
        ScriptBindings.install(in: context, pid: getPID, send: send, prepare: prepare, hasTXM: hasTXM, log: log)

        progress("Running \(script.name) against pid \(targetPID)…")
        context.evaluateScript(source)
        if pendingScriptDetach {
            do {
                try DebugTransport.interrupt(over: debugProxy)
            } catch {
                progress(error.localizedDescription)
            }
            do {
                try DebugTransport.detach(over: debugProxy)
            } catch {
                recordExecutionError(error)
            }
        }
        if let executionError { throw executionError }
        progress("JIT script finished.")
    }

    private func sendCommand(_ command: String) -> String? {
        do {
            let response = try DebugTransport.sendCommand(command, over: debugProxy)
            if command.hasPrefix("vAttach;") {
                guard DebugTransport.confirmsAttach(response) else {
                    throw StikJITError.scriptExecution("Debugger attach was not confirmed (\(response ?? "<nil>"))")
                }
                pendingScriptDetach = true
            } else if command == "D" {
                guard response == "OK" else {
                    throw StikJITError.scriptExecution("Debugger detach was not confirmed (\(response ?? "<nil>"))")
                }
                pendingScriptDetach = false
            }
            return response
        } catch {
            recordExecutionError(error)
            context?.exception = JSValue(object: error.localizedDescription, in: context)
            return nil
        }
    }

    private func prepareMemoryRegion(_ address: UInt64, length: UInt64) -> String? {
        do {
            let count = try DebugTransport.prepareMemoryRegion(address, length: length, over: debugProxy)
            if count > 0 {
                progress("Blessed \(count) JIT page(s) at 0x\(String(address, radix: 16))")
            }
            return "OK"
        } catch {
            recordExecutionError(error)
            context?.exception = JSValue(object: error.localizedDescription, in: context)
            return nil
        }
    }

    private func recordExecutionError(_ error: Error) {
        if executionError == nil {
            executionError = error as? StikJITError ?? .scriptExecution(error.localizedDescription)
            progress(error.localizedDescription)
        }
    }
}
