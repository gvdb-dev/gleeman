import Foundation

extension URLSession {
    /// A server's answer, whole, or an error once it is more than `most` bytes, unpacked: a server can send without end, and all of it would
    /// be held in memory. 128 MB is a list of tens of thousands of books. The session's own delegate is still asked about redirects.
    public func answer(for request: URLRequest, most: Int = 1 << 27) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        let task = dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                task.delegate = Gathering(most: most, done)
                task.resume()
            }
        } onCancel: { task.cancel() }
    }
}

/// Only ever called on the session's delegate queue, one call at a time.
private final class Gathering: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let most: Int
    private var done: CheckedContinuation<(Data, URLResponse), any Error>?
    private var data = Data(), response: URLResponse?

    init(most: Int, _ done: CheckedContinuation<(Data, URLResponse), any Error>) { (self.most, self.done) = (most, done) }

    private func end(_ result: Result<(Data, URLResponse), any Error>) {
        done?.resume(with: result)
        done = nil
        data = Data()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        self.response = response
        guard response.expectedContentLength <= Int64(most) else {
            end(.failure(URLError(.dataLengthExceedsMaximum)))
            return .cancel
        }
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive piece: Data) {
        guard done != nil else { return }
        guard data.count + piece.count <= most else {
            end(.failure(URLError(.dataLengthExceedsMaximum)))
            return dataTask.cancel()
        }
        data.append(piece)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error { return end(.failure(error)) }
        guard let response else { return end(.failure(URLError(.badServerResponse))) }
        end(.success((data, response)))
    }
}
