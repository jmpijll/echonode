import FluidAudio
import Foundation

/// Download/readiness state of one engine's model, for the Models settings UI.
nonisolated enum ModelStatus: Equatable {
    case notDownloaded
    case downloading(progress: Double)
    case ready
    case failed(String)
}

/// Why a `prepare` failed, so the status can say what to do about it.
nonisolated enum PrepareFailure: Equatable {
    /// Fetching the model failed, usually for lack of a connection.
    case download
    /// A model that was already on disk would not load, so downloading again
    /// cannot help until the damaged files are removed.
    case load

    init(error: any Error, hadModelOnDisk: Bool) {
        self = hadModelOnDisk && !Self.isDownloadError(error) ? .load : .download
    }

    /// FluidAudio's download errors (stalls and rate limits included, all
    /// resumable) and any URL loading error, however deeply wrapped.
    private static func isDownloadError(_ error: any Error) -> Bool {
        var current: (any Error)? = error
        for _ in 0 ..< 8 {
            guard let error = current else { return false }
            if error is ModelDownloadFailed || error is DownloadError || error is URLError || (error as NSError)
                .domain == NSURLErrorDomain {
                return true
            }
            current = (error as NSError).userInfo[NSUnderlyingErrorKey] as? any Error
        }
        return false
    }

    var message: String {
        switch self {
        case .download:
            String(localized: "Download failed — check your internet connection and try again.")
        case .load:
            String(localized: "The downloaded model couldn't be loaded. Remove the download, then download it again.")
        }
    }
}
