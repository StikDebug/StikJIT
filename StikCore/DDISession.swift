import Foundation
#if SWIFT_PACKAGE
import idevice
#else
@_implementationOnly import idevice
#endif

private func ddiMountProgressCallback(progress: size_t, total: size_t, context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let progressHandler = Unmanaged<DDIProgressBox>.fromOpaque(context).takeUnretainedValue()
    let fraction = total > 0 ? Double(progress) / Double(total) : 0
    progressHandler.handler(fraction)
}

private final class DDIProgressBox {
    let handler: (Double) -> Void
    init(_ handler: @escaping (Double) -> Void) { self.handler = handler }
}

final class DDISession {

    private let method: DDIMountMethod
    private let acquire: () throws -> DebugTransport.Tunnel
    private let release: (DebugTransport.Tunnel) -> Void

    init(method: DDIMountMethod, acquire: @escaping () throws -> DebugTransport.Tunnel,
         release: @escaping (DebugTransport.Tunnel) -> Void) {
        self.method = method
        self.acquire = acquire
        self.release = release
    }

    func isMounted() throws -> Bool {
        let tunnel = try acquire()
        defer { release(tunnel) }

        if method == .personalized {
            return try isLegacyDDIMounted(over: tunnel)
        }

        var installed: UnsafeMutablePointer<InstalledCryptexC>?
        let cryptexError = cryptexd_installed_ddi(tunnel.adapter, tunnel.handshake, &installed)
        defer { cryptexd_free_installed_cryptex(installed) }
        let cryptexQuerySucceeded = cryptexError == nil
        let queryError = cryptexError.map {
            IdeviceFFI.consume($0, fallback: "failed to query installed DDI cryptex")
        }
        if cryptexQuerySucceeded, installed != nil {
            return true
        }

        do {
            return try isLegacyDDIMounted(over: tunnel)
        } catch {
            if cryptexQuerySucceeded { return false }
            if let queryError { throw queryError }
            throw error
        }
    }

    private func isLegacyDDIMounted(over tunnel: DebugTransport.Tunnel) throws -> Bool {
        var client: OpaquePointer?
        defer { if let client { image_mounter_free(client) } }
        try IdeviceFFI.check("failed to connect to image mounter") {
            image_mounter_connect_rsd(tunnel.adapter, tunnel.handshake, &client)
        }
        guard let client else { throw StikJITError.debugProxyUnavailable }

        var devices: UnsafeMutablePointer<plist_t?>?
        var deviceCount = 0
        defer {
            if let devices {
                for index in 0..<deviceCount { plist_free(devices[index]) }
                idevice_data_free(
                    UnsafeMutableRawPointer(devices).assumingMemoryBound(to: UInt8.self),
                    UInt(deviceCount * MemoryLayout<plist_t?>.stride))
            }
        }
        do {
            try IdeviceFFI.check("failed to fetch mounted devices") {
                image_mounter_copy_devices(client, &devices, &deviceCount)
            }
        } catch let StikJITError.device(code, _, _) where code == 14 || code == 29 {
            return false
        }
        return deviceCount > 0
    }

    func mountDDI(paths: DDIPaths, progress: @escaping (Double) -> Void) throws {
        switch method {
        case .cryptex:
            try installCryptexDDI(from: URL(fileURLWithPath: paths.manifestPath).deletingLastPathComponent().path, progress: progress)
        case .personalized:
            try mountPersonalizedDDI(paths: paths, progress: progress)
        }
    }

    private func installCryptexDDI(from directoryPath: String, progress: @escaping (Double) -> Void) throws {
        progress(0)
        var assets: OpaquePointer?
        defer { if let assets { cryptex1_assets_free(assets) } }
        try IdeviceFFI.check("failed to load DDI cryptex assets") {
            directoryPath.withCString { cryptex1_assets_load($0, &assets) }
        }
        guard let assets else {
            throw StikJITError.ddiFilesMissing("DDI cryptex assets could not be loaded from \(directoryPath)")
        }

        let tunnel = try acquire()
        defer { release(tunnel) }

        try IdeviceFFI.check("failed to install DDI cryptex") {
            cryptexd_install_ddi(tunnel.adapter, tunnel.handshake, assets, nil)
        }
        progress(1)
    }

    private func mountPersonalizedDDI(paths: DDIPaths, progress: @escaping (Double) -> Void) throws {
        let imageData = try mappedFileData(atPath: paths.imagePath, description: "developer disk image")
        let trustcacheData = try mappedFileData(atPath: paths.trustcachePath, description: "developer disk image trust cache")
        let manifestData = try mappedFileData(atPath: paths.manifestPath, description: "developer disk image manifest")

        let tunnel = try acquire()
        defer { release(tunnel) }

        let uniqueChipID = try fetchUniqueChipID(over: tunnel)

        var client: OpaquePointer?
        defer { if let client { image_mounter_free(client) } }
        try IdeviceFFI.check("failed to connect to image mounter") {
            image_mounter_connect_rsd(tunnel.adapter, tunnel.handshake, &client)
        }
        guard let client else { throw StikJITError.debugProxyUnavailable }

        let progressBox = DDIProgressBox(progress)
        let context = Unmanaged.passRetained(progressBox).toOpaque()
        defer { Unmanaged<DDIProgressBox>.fromOpaque(context).release() }

        try IdeviceFFI.check("failed to mount personalized developer disk image") {
            imageData.withUnsafeBytes { imageBuffer in
                trustcacheData.withUnsafeBytes { trustcacheBuffer in
                    manifestData.withUnsafeBytes { manifestBuffer in
                        image_mounter_mount_personalized_with_callback_rsd(
                            client,
                            tunnel.adapter,
                            tunnel.handshake,
                            imageBuffer.bindMemory(to: UInt8.self).baseAddress,
                            imageData.count,
                            trustcacheBuffer.bindMemory(to: UInt8.self).baseAddress,
                            trustcacheData.count,
                            manifestBuffer.bindMemory(to: UInt8.self).baseAddress,
                            manifestData.count,
                            nil,
                            uniqueChipID,
                            ddiMountProgressCallback,
                            context)
                    }
                }
            }
        }
    }

    private func mappedFileData(atPath path: String, description: String) throws -> Data {
        guard FileManager.default.fileExists(atPath: path) else {
            throw StikJITError.ddiFilesMissing("\(description) not found at \(path)")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        guard !data.isEmpty else {
            throw StikJITError.ddiFilesMissing("\(description) is empty at \(path)")
        }
        return data
    }

    private func fetchUniqueChipID(over tunnel: DebugTransport.Tunnel) throws -> UInt64 {
        var client: OpaquePointer?
        defer { if let client { lockdownd_client_free(client) } }
        try IdeviceFFI.check("failed to connect to lockdownd") {
            lockdownd_connect_rsd(tunnel.adapter, tunnel.handshake, &client)
        }
        guard let client else { throw StikJITError.debugProxyUnavailable }

        var uniqueChipIDPlist: plist_t?
        defer { if let uniqueChipIDPlist { plist_free(uniqueChipIDPlist) } }
        try IdeviceFFI.check("failed to query UniqueChipID") {
            "UniqueChipID".withCString { lockdownd_get_value(client, $0, nil, &uniqueChipIDPlist) }
        }
        guard let uniqueChipIDPlist else {
            throw StikJITError.device(code: -1, subCode: 0, message: "UniqueChipID was not returned by lockdownd")
        }

        var value: UInt64 = 0
        plist_get_uint_val(uniqueChipIDPlist, &value)
        guard value != 0 else {
            throw StikJITError.device(code: -1, subCode: 0, message: "Failed to decode UniqueChipID")
        }
        return value
    }
}
