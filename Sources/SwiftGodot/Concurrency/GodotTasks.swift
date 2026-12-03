//
//  GodotTasks.swift
//  SwiftGodot
//
//  SwiftGodot implementation of a named Task for async/await.
//

@_spi(SwiftGodotRuntimePrivate) import SwiftGodotRuntime

/// Named tasks on ``GodotMainActor`` that follow an owner node.
///
/// A task first runs when ``GodotMainActor`` next runs its jobs: after `_process` if started
/// before then (Godot 4.5 and later), or else at the start of the next frame.  Its ``GodotFrames`` waits only advance on frames the owner has processing enabled.
/// If the owner is freed, the task is immediately cancelled.
/// Running a task under a name that is already running cancels the earlier one.  Cancelled tasks end at their current wait,
/// which throws `CancellationError` that the callsite can react to, to unwind cleanly.  Other
/// errors thrown from a task are logged.
///
/// A running task keeps its `GodotTasks` alive, so releasing your reference does not cancel
/// its tasks.  Cancel them, or free the owner, to stop them.
///
/// Call ``run(_:file:line:_:)`` on Godot's main thread, as Godot calls a node's methods.
///
/// ```swift
/// @Godot
/// class Door: Node3D {
///     lazy var tasks = GodotTasks(owner: self)
///
///     @Callable
///     func open() {
///         tasks.run("Open") { frames in
///             animation.play("open")
///             try await frames.wait(for: animation.animationFinished)
///             try await frames.wait(seconds: 2)
///             animation.play("close")
///         }
///     }
/// }
/// ```
public final class GodotTasks: @unchecked Sendable {
    private struct Entry {
        let token: UInt64
        let task: Task<Void, Never>
    }

    private let owner: FramesOwner
    private let lock = NIOLock()
    private var tasks: [String: Entry] = [:]
    private var freeObservation: ObjectFreeObservation?

    nonisolated(unsafe) private static var live: [ObjectIdentifier: Weak] = [:]
    private static let liveLock = NIOLock()

    private struct Weak {
        weak var tasks: GodotTasks?
    }

    /// Creates the tasks of `owner`.
    ///
    /// The owner is not retained.  Call this on Godot's main thread.
    ///
    /// - Parameter owner: The node the tasks follow.  They advance only on frames where it
    ///   is in the tree and can process, and are cancelled when it is freed.
    public init(owner: Node) {
        self.owner = FramesOwner(owner)
        freeObservation = ObjectFreeObservers.observe(owner) { [weak self] in
            self?.cancelAll()
        }
        Self.liveLock.withLockVoid {
            Self.live[ObjectIdentifier(self)] = Weak(tasks: self)
        }
    }

    deinit {
        freeObservation?.cancel()
        let id = ObjectIdentifier(self)
        Self.liveLock.withLockVoid {
            _ = Self.live.removeValue(forKey: id)
        }
        cancelAll()
    }

    /// Runs `body` as the task `name`, replacing any task already running under that name.
    ///
    /// Must be called on Godot's main thread, and traps anywhere else: `body` takes the
    /// caller's state, which is not `Sendable`, to the main thread.  It is not
    /// `@GodotMainActor`, so that a node's `_ready`, `_process` or `@Callable` methods,
    /// which Godot calls on its main thread but are not isolated, can call it directly.
    ///
    /// - Parameters:
    ///   - name: The task's name, unique among this owner's tasks.
    ///   - file: The caller's file, reported if called off the main thread.
    ///   - line: The caller's line, reported if called off the main thread.
    ///   - body: The task, given the owner's ``GodotFrames``.
    public func run(
        _ name: String,
        file: StaticString = #fileID,
        line: UInt = #line,
        _ body: nonisolated(nonsending) @escaping (GodotFrames) async throws -> Void
    ) {
        GodotMainActor.assumeIsolated({ }, file: file, line: line)
        cancel(name)
        let token = FrameClock.shared.makeTaskToken()
        let frames = GodotFrames(owner: owner, taskToken: token)
        let owner = owner
        // Stored under the lock it is created in, so `finished` cannot run before the
        // entry exists and leave it behind.
        lock.lock()
        defer { lock.unlock() }
        tasks[name] = Entry(token: token, task: Task { @GodotMainActor [self] in
            do {
                // Start on a frame the owner can process, as its _process would
                if owner.state != .ready {
                    try await frames.next()
                }
                try Task.checkCancellation()
                try await body(frames)
            } catch is CancellationError {
            } catch {
                GD.printErr("Task \"\(name)\" failed: \(error)")
            }
            self.finished(name, token: token)
        })
    }

    /// Whether a task named `name` is running.  This includes a task that was started but has
    /// not had its first run yet, and one that is paused with the owner.
    public func isRunning(_ name: String) -> Bool {
        lock.withLock { tasks[name] != nil }
    }

    /// Cancels the task `name`, if one is running.
    public func cancel(_ name: String) {
        cancel { $0 == name }
    }

    /// Cancels every task whose name matches.
    ///
    /// ```swift
    /// tasks.cancel { $0.hasPrefix("Attack") }
    /// ```
    public func cancel(where matches: (String) -> Bool) {
        let removed = lock.withLock { () -> [Entry] in
            let names = tasks.keys.filter(matches)
            return names.compactMap { tasks.removeValue(forKey: $0) }
        }
        for entry in removed {
            entry.task.cancel()
            FrameClock.shared.cancel(taskToken: entry.token)
        }
    }

    /// Cancels every task.
    public func cancelAll() {
        cancel { _ in true }
    }

    private func finished(_ name: String, token: UInt64) {
        lock.withLockVoid {
            if tasks[name]?.token == token {
                tasks.removeValue(forKey: name)
            }
        }
    }

    /// Cancels the tasks of every `GodotTasks`, as the engine shuts down.
    static func cancelEverything() {
        let all = liveLock.withLock { live.values.compactMap(\.tasks) }
        for tasks in all {
            tasks.cancelAll()
        }
    }
}
