import DictationCore
import Foundation

/// Downloads a model file with progress, for the model store.
final class URLSessionDownloader: NSObject, ModelDownloading, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct Job {
        var destination: URL
        var progress: @Sendable (Double) -> Void
        var continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var jobs: [Int: Job] = [:]
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)

    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let task = session.downloadTask(with: url)
            lock.withLock { jobs[task.taskIdentifier] = Job(destination: destination, progress: progress, continuation: cont) }
            task.resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0,
              let job = lock.withLock({ jobs[downloadTask.taskIdentifier] }) else { return }
        job.progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let job = lock.withLock({ jobs.removeValue(forKey: downloadTask.taskIdentifier) }) else { return }
        // The temporary file is deleted when this method returns, so move it now.
        do {
            if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            // Staging paths are unique. Do not clear a destination that appeared in transit.
            try FileManager.default.moveItem(at: location, to: job.destination)
            job.continuation.resume()
        } catch {
            job.continuation.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error,
              let job = lock.withLock({ jobs.removeValue(forKey: task.taskIdentifier) }) else { return }
        job.continuation.resume(throwing: error)
    }
}
