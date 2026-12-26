#if HONBAKO_APP
import Foundation
import JavaScriptCore

final class JavaExtensionScript: @unchecked Sendable {
    struct Refused: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }

    private static let timeLimit: TimeInterval = 30
    private static let lost = Counter()

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func add(_ change: Int) { lock.withLock { count += change } }
    }

    private enum Job { case run(String), bind(String, [String]), end }

    private let condition = NSCondition()
    private var jobs: [Job] = []
    private var reply: [String: Any]?
    private var response: (value: Any?, failure: String?)?
    private var closed = false, isLost = false

    init() throws {
        guard Self.lost.value < 2 else { throw Refused("Earlier scripts are still running") }
        let thread = Thread { [self] in work() }
        thread.name = "Honbako extension script"
        thread.stackSize = 4 * 1024 * 1024
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func run(_ source: String) throws -> [String: Any] {
        put(.run(source))
        return try wait()
    }

    func answer(_ value: Any?, failure: String?) throws -> [String: Any] {
        condition.withLock { response = (value, failure); condition.broadcast() }
        return try wait()
    }

    func bind(_ name: String, methods: [String]) { put(.bind(name, methods)) }

    func close() {
        condition.withLock { closed = true; jobs = [.end]; condition.broadcast() }
    }

    private func put(_ job: Job) {
        condition.withLock { jobs.append(job); condition.broadcast() }
    }

    private func wait() throws -> [String: Any] {
        condition.lock()
        defer { condition.unlock() }
        let end = Date(timeIntervalSinceNow: Self.timeLimit)
        while reply == nil {
            if closed { throw Refused("The script engine is closed") }
            guard condition.wait(until: end) else {
                closed = true
                isLost = true
                Self.lost.add(1)
                throw Refused("The script took too long")
            }
        }
        defer { reply = nil }
        return reply!
    }

    private func work() {
        let context = JSContext()!
        while true {
            condition.lock()
            while jobs.isEmpty { condition.wait() }
            let job = jobs.removeFirst()
            condition.unlock()
            switch job {
                case .end: return
                case let .bind(name, methods): install(name, methods, in: context)
                case let .run(source):
                    autoreleasepool {
                        context.exception = nil
                        let value = context.evaluateScript(source)
                        let failure = context.exception?.toString()
                        let result: [String: Any] = failure.map { ["error": $0] } ?? ["value": Self.plain(value)]
                        condition.withLock {
                            if isLost { Self.lost.add(-1); isLost = false; jobs = [.end] } else { reply = result; condition.broadcast() }
                        }
                    }
            }
        }
    }

    private func install(_ name: String, _ methods: [String], in context: JSContext) {
        guard let object = JSValue(newObjectIn: context) else { return }
        for method in methods {
            let call: @convention(block) () -> Any? = { [weak self] in
                let given = (JSContext.currentArguments() as? [JSValue] ?? []).map { Self.plain($0) }
                guard let self, let context = JSContext.current() else { return nil }
                let (value, failure) = ask(["name": name, "method": method, "arguments": given])
                if let failure { context.exception = JSValue(newErrorFromMessage: failure, in: context) }
                return value is NSNull ? nil : value
            }
            object.setObject(call, forKeyedSubscript: method as NSString)
        }
        context.setObject(object, forKeyedSubscript: name as NSString)
    }

    private func ask(_ call: [String: Any]) -> (Any?, String?) {
        condition.lock()
        defer { condition.unlock() }
        response = nil
        reply = ["call": call]
        condition.broadcast()
        while response == nil, !closed { condition.wait() }
        return response.map { ($0.value, $0.failure) } ?? (nil, "closed")
    }

    private static func plain(_ value: JSValue?, depth: Int = 0) -> Any {
        guard let value, !value.isNull, !value.isUndefined else { return NSNull() }
        if value.isBoolean { return value.toBool() }
        if value.isNumber { return ["n": String(value.toDouble())] }
        if value.isString { return value.toString() ?? "" }
        guard value.isArray, depth < 8 else { return NSNull() }
        let count = min(Int(value.objectForKeyedSubscript("length")?.toInt32() ?? 0), 100_000)
        return (0..<count).map { plain(value.atIndex($0), depth: depth + 1) }
    }
}
#endif
