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
    public let stream: AsyncThrowingStream<Element, any Error>
    private let lock = NSLock()
    private var stopHandler: (@Sendable () -> Void)?

    init(stream: AsyncThrowingStream<Element, any Error>, stop: @escaping @Sendable () -> Void) {
        self.stream = stream
        self.stopHandler = stop
    }

    /// Terminates the process. Safe to call more than once.
    public func stop() {
        lock.lock()
        let handler = stopHandler
        stopHandler = nil
        lock.unlock()
        handler?()
    }

    deinit { stop() }
}

/// Streams newline-delimited output from a long-running Mole process.
///
/// `status --watch` emits one complete JSON object per line on an interval and
/// runs until killed, which maps onto an `AsyncSequence`.
public enum MoleStream {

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
            }
        }

        return MoleWatch(stream: stream) {
            if process.isRunning { process.terminate() }
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
        }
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

        return MoleWatch(stream: stream) { source.stop() }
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
