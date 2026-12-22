import Foundation
import Testing
@testable import RPMUpload

private let address = URL(string: "https://bucket.s3.eu-west-1.amazonaws.com/blob?X-Amz-Signature=abc")!

@Test func putsTheFilesBytesWithTheChecksumAndNoCredential() async throws {
    let bytes = Data((0..<5000).map { UInt8($0 % 251) })
    let file = try temporaryFile(bytes)
    let seen = Box<(URLRequest, Data)>()
    let session = stubbedSession(.reply { request, body in
        seen.value = (request, body)
        return (status(request, 200), Data())
    })
    let last = Box<Double>()

    try await SessionTransfer(session: session).put(file, to: address, contentType: "audio/flac",
                                                    checksum: "c2hhMjU2", overMobileData: false) { last.value = $0 }

    let (request, body) = try #require(seen.value)
    #expect(request.httpMethod == "PUT")
    #expect(request.url == address)
    #expect(body == bytes)
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "audio/flac")
    #expect(request.value(forHTTPHeaderField: "x-amz-checksum-sha256") == "c2hhMjU2")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(request.value(forHTTPHeaderField: "X-RPM-Key") == nil)
    #expect(last.value == 1)
}

@Test func noChecksumSendsNoChecksumHeader() async throws {
    let seen = Box<URLRequest>()
    let session = stubbedSession(.reply { request, _ in
        seen.value = request
        return (status(request, 200), Data())
    })
    try await SessionTransfer(session: session).put(try temporaryFile(Data("{}".utf8)), to: address,
                                                    contentType: "application/json", checksum: nil,
                                                    overMobileData: true) { _ in }
    #expect(try #require(seen.value).value(forHTTPHeaderField: "x-amz-checksum-sha256") == nil)
}

@Test func aRefusalCarriesItsStatus() async throws {
    let session = stubbedSession(.reply { request, _ in (status(request, 403), Data("<Error/>".utf8)) })
    await #expect(throws: TransferError.refused(status: 403)) {
        try await SessionTransfer(session: session).put(try temporaryFile(Data([1])), to: address,
                                                        contentType: "audio/mpeg", checksum: nil,
                                                        overMobileData: false) { _ in }
    }
}

@Test func aDroppedLineIsInterrupted() async throws {
    let session = stubbedSession(.fail(.networkConnectionLost))
    do {
        try await SessionTransfer(session: session).put(try temporaryFile(Data([1])), to: address,
                                                        contentType: "audio/mpeg", checksum: nil,
                                                        overMobileData: false) { _ in }
        Issue.record("the put did not fail")
    } catch let error as TransferError {
        guard case .interrupted = error else { Issue.record("\(error)"); return }
    }
}

@Test func cancellingTheTaskStopsThePut() async throws {
    let session = stubbedSession(.hang)
    let file = try temporaryFile(Data([1, 2, 3]))
    let put = Task {
        try await SessionTransfer(session: session).put(file, to: address, contentType: "audio/mpeg",
                                                        checksum: nil, overMobileData: false) { _ in }
    }
    try await Task.sleep(for: .milliseconds(100))
    let started = ContinuousClock.now
    put.cancel()
    await #expect(throws: CancellationError.self) { try await put.value }
    #expect(ContinuousClock.now - started < .seconds(1))
}

private func noProgress(_: Double) {}

@Test func aCancelBeforeTheWaiterIsInPlaceEndsTheWait() async throws {
    let waiters = TransferWaiters()
    // The caller's task was cancelled before the PUT's waiter was put in place: the URLSession task must
    // not be cancelled yet, because its end could arrive before anyone waits for it.
    #expect(waiters.cancel(7) == false)

    let started = Locked<Bool?>(nil)
    await #expect(throws: CancellationError.self) {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            started.value = waiters.wait(7, TransferWaiters.Waiting(continuation: continuation, progress: noProgress))
        }
    }
    #expect(started.value == false)
    #expect(waiters.end(7) == nil)
}

@Test func aCancelWhileTheWaiterIsInPlaceCancelsTheTask() async throws {
    let waiters = TransferWaiters()
    let ended = Locked(false)
    let wait = Task {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            #expect(waiters.wait(8, TransferWaiters.Waiting(continuation: continuation, progress: noProgress)))
        }
        ended.value = true
    }
    _ = try await value { waiters.progress(of: 8) }

    #expect(waiters.cancel(8) == true)
    // The task's own end resumes the waiter, once.
    waiters.end(8)?.continuation.resume()
    #expect(waiters.end(8) == nil)
    try await wait.value
    #expect(ended.value)
}
