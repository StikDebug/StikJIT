import Foundation

public struct DiskImage: Hashable, Sendable {
    private let platform: String
    private let method: DDIMountMethod

    public init(isTV: Bool, major: Int, minor: Int) {
        platform = isTV ? "tvOS" : "iOS"
        method = .forVersion(OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0))
    }

    public var isAppleTV: Bool { platform == "tvOS" }
    public var usesCryptex: Bool { method == .cryptex }

    public var directoryName: String {
        DDIDownloadCatalog.directoryName(platform: platform, method: method)
    }

    private func paths(in directory: URL) -> DDIPaths {
        DDIPaths(imagePath: directory.appendingPathComponent("Image.dmg").path,
                 trustcachePath: directory.appendingPathComponent("Image.dmg.trustcache").path,
                 manifestPath: directory.appendingPathComponent("BuildManifest.plist").path)
    }

    public func files(in directory: URL) -> [(name: String, url: URL)] {
        DDIDownloadCatalog.items(for: paths(in: directory), platform: platform, method: method)
            .map { ($0.name, $0.url) }
    }

    public static func download(_ url: URL, to destination: URL) async throws {
        try await DDIDownloadCatalog.downloadFile(from: url, to: destination, session: .shared)
    }

    private func session(adapter: OpaquePointer, handshake: OpaquePointer) -> DDISession {
        DDISession(method: method, acquire: {
            DebugTransport.Tunnel(adapter: adapter, handshake: handshake)
        }, release: { _ in })
    }

    public func isMounted(adapter: OpaquePointer, handshake: OpaquePointer) throws -> Bool {
        try session(adapter: adapter, handshake: handshake).isMounted()
    }

    public func mount(from directory: URL, adapter: OpaquePointer, handshake: OpaquePointer) throws {
        try session(adapter: adapter, handshake: handshake).mountDDI(paths: paths(in: directory), progress: { _ in })
    }
}
