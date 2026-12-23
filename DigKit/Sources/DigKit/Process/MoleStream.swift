import Foundation

/// A running `mo` process that emits values until stopped.
///
/// ## Why this is a handle and not a bare `AsyncThrowingStream`
///
/// `AsyncThrowingStream.onTermination` fires when the stream's storage is
/// released — which does *not* happen just because a consumer breaks out of its
/// `for await` loop, if anything still holds the stream. dig's dashboard keeps
/// its stream in an observable model for the lifetime of the view, so relying on
/// that callback alone leaks a `status-go` process on every restart.
///
/// Owning the process explicitly makes the lifetime obvious: hold the watch for
/// as long as you want samples, call ``stop()``, or simply let it deinit.
public final class MoleWatch<Element: Sendable>: @unchecked Sendable {
    public let stream: MoleSequence<Element>
    private let lock = NSLock()
    private var stopHandler: (@Sendable () -> Void)?
    private let exited: @Sendable () async -> Void

    init(
        stream: AsyncThrowingStream<Element, any Error>,
        stop: @escaping @Sendable () -> Void,
        exited: @escaping @Sendable () async -> Void
    ) {
        self.stream = MoleSequence(base: stream, terminate: stop, exited: exited)
        self.stopHandler = stop
        self.exited = exited
    }

    /// Terminates the process. Safe to call more than once.
    public func stop() {
        lock.lock()
        let handler = stopHandler
        stopHandler = nil
        lock.unlock()
        handler?()
    }

    /// Terminates the process and returns only once it has really exited,
    /// escalating to SIGKILL if SIGTERM is ignored. Callers that restore state
    /// the process was using (the whitelist) must await this first.
    public func stopAndWait() async {
        stop()
        await exited()
    }

    deinit { stop() }
}

/// The values from a ``MoleWatch``. Behaves like the stream it wraps, with one
/// difference: when the *consuming task is cancelled* it terminates the process
/// and does not return until that process has exited. A plain
/// `AsyncThrowingStream` ends its `for await` the instant the task is
/// cancelled, which let a caller restore the whitelist while `mo clean` was
/// still running.
public struct MoleSequence<Element: Sendable>: AsyncSequence, Sendable {
    let base: AsyncThrowingStream<Element, any Error>
    let terminate: @Sendable () -> Void
    let exited: @Sendable () async -> Void

    public struct AsyncIterator: AsyncIteratorProtocol {
        var base: AsyncThrowingStream<Element, any Error>.Iterator
        let terminate: @Sendable () -> Void
        let exited: @Sendable () async -> Void

        public mutating func next() async throws -> Element? {
            let terminate = self.terminate
            var iterator = base
            let result: Result<Element?, any Error>
            do {
                result = .success(try await withTaskCancellationHandler {
                    try await iterator.next()
                } onCancel: {
                    terminate()
                })
            } catch {
                result = .failure(error)
            }
            base = iterator
            if Task.isCancelled { await exited() }
            return try result.get()
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(base: base.makeAsyncIterator(), terminate: terminate, exited: exited)
    }
}

/// Fires once when the child has exited and its output has been flushed.
private final class ExitLatch: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func fire() {
        lock.lock()
        done = true
        let pending = waiters
        waiters = []
        lock.unlock()
        pending.forEach { $0.resume() }
    }

    /// Does not observe task cancellation: it is used *because* we were cancelled.
    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if done {
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }
}

/// Streams newline-delimited output from a long-running Mole process.
///
/// `status --watch` emits one complete JSON object per line on an interval and
/// runs until killed, which maps onto an `AsyncSequence`.
public enum MoleStream {

    /// How long a terminated child gets before it is sent SIGKILL.
    static let killGrace: Double = 3

    /// Starts a process and yields each complete line it writes to stdout.
    ///
    /// A partial trailing line is held until its newline arrives, so consumers
    /// never see a truncated JSON object.
    ///
    /// - Parameter processDidStart: Receives the child's pid once it launches.
    public static func lines(
        _ invocation: MoleInvocation,
        processDidStart: (@Sendable (Int32) -> Void)? = nil
    ) -> MoleWatch<String> {
        let process = Foundation.Process()
        process.executableURL = invocation.executable
        process.arguments = invocation.arguments
        process.environment = MoleProcess.environment(overriding: invocation.environmentOverrides)

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        let inPipe: Pipe? = invocation.standardInput == nil ? nil : Pipe()
        process.standardInput = inPipe ?? FileHandle.nullDevice

        let buffer = LineBuffer()
        let stderrSink = ErrorSink()
        let latch = ExitLatch()

        let stream = AsyncThrowingStream<String, any Error> { continuation in
            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                guard !chunk.isEmpty else { return }
                for line in buffer.consume(chunk) { continuation.yield(line) }
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                stderrSink.append(handle.availableData)
            }

            process.terminationHandler = { process in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                if let rest = try? outPipe.fileHandleForReading.readToEnd(), !rest.isEmpty {
                    for line in buffer.consume(rest) { continuation.yield(line) }
                }
                if let line = buffer.flush() { continuation.yield(line) }

                // SIGTERM is how we stop the process ourselves, so an uncaught
                // signal is an ordinary end-of-stream rather than a failure.
                if process.terminationReason == .uncaughtSignal || process.terminationStatus == 0 {
                    continuation.finish()
                } else {
                    continuation.finish(
                        throwing: MoleError.commandFailed(
                            exitCode: process.terminationStatus,
                            stderr: stderrSink.text
                        )
                    )
                }
                latch.fire()
            }

            // Still worth wiring: covers the case where the consumer drops both
            // the watch and the stream at once.
            continuation.onTermination = { _ in
                if process.isRunning { process.terminate() }
            }

            do {
                try process.run()
                if let stdin = invocation.standardInput, let inPipe {
                    let writer = inPipe.fileHandleForWriting
                    try? writer.write(contentsOf: Data(stdin.utf8))
                    try? writer.close()
                }
                processDidStart?(process.processIdentifier)
            } catch {
                continuation.finish(throwing: MoleError.launchFailed(error.localizedDescription))
                latch.fire()
            }
        }

        return MoleWatch(
            stream: stream,
            stop: {
                if process.isRunning { process.terminate() }
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
            },
            exited: {
                if process.isRunning { process.terminate() }
                // SIGTERM can be ignored; do not let a stuck child hold a
                // caller (and its whitelist restore) forever.
                let escalation = DispatchWorkItem {
                    guard process.isRunning else { return }
                    let pid = process.processIdentifier
                    kill(-pid, SIGKILL)
                    kill(pid, SIGKILL)
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + killGrace, execute: escalation)
                await latch.wait()
                escalation.cancel()
            }
        )
    }

    /// Starts a process and decodes each line as `T`.
    ///
    /// A line that fails to decode is skipped rather than ending the stream —
    /// the CLI can interleave a warning, and one bad sample should not take down
    /// a dashboard that is otherwise updating fine.
    public static func decoded<T: Decodable & Sendable>(
        _ type: T.Type,
        from invocation: MoleInvocation,
        processDidStart: (@Sendable (Int32) -> Void)? = nil
    ) -> MoleWatch<T> {
        let source = lines(invocation, processDidStart: processDidStart)

        let stream = AsyncThrowingStream<T, any Error> { continuation in
            let task = Task {
                do {
                    let decoder = JSONDecoder()
                    for try await line in source.stream {
                        guard let data = line.data(using: .utf8) else { continue }
                        if let value = try? decoder.decode(T.self, from: data) {
                            continuation.yield(value)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                source.stop()
            }
        }

        return MoleWatch(
            stream: stream,
            stop: { source.stop() },
            exited: { await source.stopAndWait() }
        )
    }
}

// MARK: - Buffers

/// Accumulates bytes and hands back only complete lines.
private final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()

    func consume(_ chunk: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        pending.append(chunk)

        var lines: [String] = []
        while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let lineData = pending.subdata(in: pending.startIndex..<newline)
            pending.removeSubrange(pending.startIndex...newline)
            let line = String(decoding: lineData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty { lines.append(line) }
        }
        return lines
    }

    /// Any trailing bytes with no terminating newline.
    func flush() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !pending.isEmpty else { return nil }
        let line = String(decoding: pending, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        pending.removeAll()
        return line.isEmpty ? nil : line
    }
}

private final class ErrorSink: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        data.append(chunk)
    }

    var text: String {
        lock.withLock {
            String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
