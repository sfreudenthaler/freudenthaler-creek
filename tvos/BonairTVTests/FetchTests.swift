import Foundation
import Testing
@testable import BonairTV

// Mirrors FetchTest.kt. The 5xx → retryable mapping is one line in fetchOnce; this checks the retry loop.

/// Runs the loop over [errors] in order (nil = success, the last one repeats) and counts calls.
private func run(_ errors: [XtreamError?]) async -> (Result<String, Error>, Int) {
    var calls = 0
    do {
        let s = try await retryingServerErrors(pause: .zero) { () async throws -> String in
            defer { calls += 1 }
            if let e = errors[min(calls, errors.count - 1)] { throw e }
            return "ok"
        }
        return (.success(s), calls)
    } catch {
        return (.failure(error), calls)
    }
}

private let busy = XtreamError("Server error 503", retryable: true)

@Test func serverErrorIsRetriedUntilItClears() async throws {
    let (result, calls) = await run([busy, busy, nil])
    #expect(try result.get() == "ok")
    #expect(calls == 3)
}

@Test func serverErrorThatNeverClearsGivesUpRetryable() async {
    let (result, calls) = await run([busy])
    #expect(throws: busy) { try result.get() }
    #expect(calls == 8)
}

@Test func otherErrorsAreNotRetried() async {
    let (result, calls) = await run([XtreamError("Invalid username or password")])
    #expect(throws: XtreamError("Invalid username or password")) { try result.get() }
    #expect(calls == 1)
}
