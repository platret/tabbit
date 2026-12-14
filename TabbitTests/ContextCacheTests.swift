import XCTest
@testable import Tabbit

/// A clock the test moves by hand.
final class ContextTestClock {
    var now = Date(timeIntervalSince1970: 1_000_000)
    func advance(_ seconds: TimeInterval) { now += seconds }
}

/// Counts calls from background loads.
final class ContextCallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func increment() {
        lock.lock()
        value += 1
        lock.unlock()
    }
}

@MainActor
final class ContextCacheTests: XCTestCase {
    func testStoreExpiresValuesAfterTheirLifetime() {
        let clock = ContextTestClock()
        var store = ExpiringStore<String, Int>(lifetime: 5, now: { clock.now })
        store.store(1, for: "a")

        clock.advance(4.9)
        XCTAssertEqual(store.value(for: "a"), 1)

        clock.advance(0.2)
        XCTAssertNil(store.value(for: "a"))
    }

    func testStorePrunesExpiredEntriesOnWrite() {
        let clock = ContextTestClock()
        var store = ExpiringStore<Int, Int>(lifetime: 1, now: { clock.now })
        for key in 0..<10 { store.store(key, for: key) }
        XCTAssertEqual(store.count, 10)

        clock.advance(2)
        store.store(99, for: 99)
        XCTAssertEqual(store.count, 1)
    }

    func testLoaderServesRepeatedRequestsFromTheCacheUntilExpiry() async {
        let clock = ContextTestClock()
        let loader = CachedLoader<String, String>(lifetime: 5, now: { clock.now })
        let loads = ContextCallCounter()
        let load: @Sendable () async -> String? = {
            loads.increment()
            return "page text"
        }

        let first = await loader.value(for: "field", timeout: .seconds(2), load: load)
        await settle()
        let second = await loader.value(for: "field", timeout: .seconds(2), load: load)
        XCTAssertEqual(first, "page text")
        XCTAssertEqual(second, "page text")
        XCTAssertEqual(loads.count, 1)

        clock.advance(6)
        _ = await loader.value(for: "field", timeout: .seconds(2), load: load)
        XCTAssertEqual(loads.count, 2)
    }

    func testLoaderCachesNilResults() async {
        let clock = ContextTestClock()
        let loader = CachedLoader<String, String>(lifetime: 5, now: { clock.now })
        let loads = ContextCallCounter()
        let load: @Sendable () async -> String? = {
            loads.increment()
            return nil
        }

        _ = await loader.value(for: "native field", timeout: .seconds(2), load: load)
        await settle()
        let again = await loader.value(for: "native field", timeout: .seconds(2), load: load)

        XCTAssertNil(again)
        XCTAssertEqual(loads.count, 1)
        XCTAssertNil(loader.cachedValue(for: "native field"))
    }

    func testSlowLoadMissesTheDeadlineThenFillsTheCache() async {
        let clock = ContextTestClock()
        let loader = CachedLoader<String, String>(lifetime: 5, now: { clock.now })
        let loads = ContextCallCounter()
        let load: @Sendable () async -> String? = {
            loads.increment()
            try? await Task.sleep(for: .milliseconds(150))
            return "late text"
        }

        let started = ContinuousClock.now
        let first = await loader.value(for: "window", timeout: .milliseconds(20), load: load)
        XCTAssertNil(first)
        XCTAssertLessThan(ContinuousClock.now - started, .milliseconds(120), "the caller is not held past its deadline")

        // A second keystroke while the load is still running joins it instead of starting another.
        _ = await loader.value(for: "window", timeout: .milliseconds(20), load: load)
        XCTAssertEqual(loads.count, 1)

        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(loader.cachedValue(for: "window"), "late text")
        let cached = await loader.value(for: "window", timeout: .milliseconds(20), load: load)
        XCTAssertEqual(cached, "late text")
        XCTAssertEqual(loads.count, 1)
    }

    func testDeadlineReturnsTheValueWhenItArrivesInTime() async {
        let task = Task<Int?, Never> { 7 }
        let value = await TaskDeadline.value(of: task, within: .seconds(1))
        XCTAssertEqual(value, 7)
    }

    /// Lets the loader's completion hop back to the main actor and store the result.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(30))
    }
}
