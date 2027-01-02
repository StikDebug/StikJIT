import Foundation

@available(iOS 17.4, tvOS 17.4, *)
public actor DeveloperDiskImageService {

    private static let sharedInstance = DeveloperDiskImageService()

    public static var shared: DeveloperDiskImageService { sharedInstance }

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func downloadIfNeeded(to paths: DDIPaths, progress: @escaping (Double, String) -> Void = { _, _ in }) async throws {
        guard !paths.allFilesUsable else { return }
        try await download(to: paths, progress: progress)
    }

    public func download(to paths: DDIPaths, progress: @escaping (Double, String) -> Void = { _, _ in }) async throws {
        let items = DDIDownloadCatalog.items(for: paths)

        let total = Double(items.count)
        for (index, item) in items.enumerated() {
            progress(Double(index) / total, "Downloading \(item.name)...")
            try await DDIDownloadCatalog.downloadFile(from: item.url, to: URL(fileURLWithPath: item.destinationPath), session: session)
            progress(Double(index + 1) / total, "\(item.name) ready")
        }
        if DDIMountMethod.current == .personalized {
            try paths.removeCryptexOnlyFiles()
        }
    }
}
