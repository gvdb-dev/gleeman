import Foundation
import Synchronization

extension URLSession {
    /// A server's answer, whole, or an error once it is more than `most` bytes, unpacked: a server can send without end, and all of it would
    /// be held in memory, and reading it takes some ten times as much. 64 MB is a list of tens of thousands of books. A server that has not been
    /// signed in to is given far less. The session's own delegate is still asked about redirects.
    public func answer(for request: URLRequest, most: Int = 1 << 26) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        let task = dataTask(with: request), gathering = Gathering(most: most)
        task.delegate = gathering
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                gathering.wait(done)
                task.resume()
            }
        } onCancel: {
            task.cancel()
            // Cancelled before it began, a task may tell nobody.
            gathering.end(.failure(URLError(.cancelled)))
        }
    }
}

/// Ends once, whoever is first: the last byte, the limit or a cancel, each on a thread of its own.
private final class Gathering: NSObject, URLSessionDataDelegate, Sendable {
    typealias Answer = Result<(Data, URLResponse), any Error>
    private struct State { var data = Data(), response: URLResponse?, done: CheckedContinuation<(Data, URLResponse), any Error>?, answer: Answer? }

    private let most: Int, state = Mutex(State())
    init(most: Int) { self.most = most }

    func wait(_ done: CheckedContinuation<(Data, URLResponse), any Error>) {
        let answer = state.withLock { state in
            if state.answer == nil { state.done = done }
            return state.answer
        }
        if let answer { done.resume(with: answer) }
    }

    func end(_ answer: Answer) {
        let done = state.withLock { state in
            guard state.answer == nil else { return nil as CheckedContinuation<(Data, URLResponse), any Error>? }
            state.answer = answer
            state.data = Data()
            defer { state.done = nil }
            return state.done
        }
        done?.resume(with: answer)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        state.withLock { $0.response = response }
        guard response.expectedContentLength <= Int64(most) else {
            end(.failure(URLError(.dataLengthExceedsMaximum)))
            return .cancel
        }
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive piece: Data) {
        let isTooMuch = state.withLock { state in
            guard state.answer == nil else { return false }
            guard state.data.count + piece.count <= most else { return true }
            state.data.append(piece)
            return false
        }
        guard isTooMuch else { return }
        end(.failure(URLError(.dataLengthExceedsMaximum)))
        dataTask.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error { return end(.failure(error)) }
        let (data, response) = state.withLock { ($0.data, $0.response) }
        guard let response else { return end(.failure(URLError(.badServerResponse))) }
        end(.success((data, response)))
    }
}
