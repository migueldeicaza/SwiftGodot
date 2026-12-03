//
//  ConcurrencyDocumentationTests.swift
//  SwiftGodotTestExtension
//
//  Checks the statements that the Concurrency article makes, and that the other
//  concurrency suites do not already cover.  If one of these fails, correct the article
//  (Sources/SwiftGodot/SwiftGodot.docc/Concurrency.md) or the code.
//

import SwiftGodot
import SwiftGodotTestMacros

/// Calls a closure from `_process`, and counts its `_process` calls.
@Godot
final class ProcessHookNode: Node {
    var onProcess: (() -> Void)?
    var processCount = 0

    override func _process(delta: Double) {
        processCount += 1
        onProcess?()
    }
}

/// State that the tests share with task bodies and `_process` hooks.
private final class DocProbe: @unchecked Sendable {
    var events: [String] = []
    var armed = false
    var emitFrame: Int?
    var emitProcessCount: Int?
    var resumeFrame: Int?
    var resumeProcessCount: Int?
    var flag = false
}

@GodotMainActor
private func isOnGodotMainThread() -> Bool {
    OS.getThreadCallerId() == OS.getMainThreadId()
}

private func currentFrame() -> Int {
    Int(Engine.getProcessFrames())
}

/// Godot 4.5 added the main loop callbacks that `GodotMainActor` uses.
private func hasMainLoopCallbacks() -> Bool {
    let info = Engine.getVersionInfo()
    let major = Int(info["major"]) ?? 0
    let minor = Int(info["minor"]) ?? 0
    return major > 4 || (major == 4 && minor >= 5)
}

@SwiftGodotTestSuite
final class ConcurrencyDocumentationTests {
    public static var registeredTypes: [Object.Type] {
        [ProcessHookNode.self]
    }

    @GodotMainActor
    private func tree() throws -> SceneTree {
        guard let tree = Engine.getMainLoop() as? SceneTree else {
            throw TaskTestFailure()
        }
        return tree
    }

    @GodotMainActor
    private func add<T: Node>(_ node: T) throws -> T {
        try tree().root.addChild(node: node)
        return node
    }

    // MARK: Running code on GodotMainActor

    /// "From a different thread, use `await`. The call moves to the main thread of Godot."
    @GodotMainActor
    public func testAwaitFromADetachedTaskRunsOnTheMainThread() async throws {
        let result = await Task.detached { () -> (Bool, Bool) in
            let before = OS.getThreadCallerId() == OS.getMainThreadId()
            let after = await isOnGodotMainThread()
            return (before, after)
        }.value
        assertFalse(result.0, "the detached task itself is not on the main thread")
        assertTrue(result.1, "the awaited @GodotMainActor function is on the main thread")
    }

    /// "`assumeIsolated` calls isolated code immediately" from `_process`.
    @GodotMainActor
    public func testAssumeIsolatedFromProcess() async throws {
        let probe = DocProbe()
        let node = try add(ProcessHookNode())
        node.onProcess = {
            GodotMainActor.assumeIsolated {
                probe.flag = isOnGodotMainThread()
            }
        }
        try await waitUntil("_process to run") { node.processCount > 0 }
        assertTrue(probe.flag)
        node.onProcess = nil
        node.queueFree()
    }

    // MARK: GodotFrames rules

    /// "`waitUntil` ... If the condition is already true, it does not wait", and
    /// `wait(frames: 0)` returns at once.
    @GodotMainActor
    public func testWaitsThatDoNotWait() async throws {
        let frames = GodotFrames()
        try await frames.next()
        let start = currentFrame()
        try await frames.wait(frames: 0)
        try await frames.waitUntil { true }
        try await frames.wait(seconds: 0)
        assertEqual(currentFrame(), start, "none of these suspended to a later frame")
    }

    /// "`wait(seconds:)` ... always waits for a minimum of one frame."
    @GodotMainActor
    public func testWaitSecondsWaitsAtLeastOneFrame() async throws {
        let frames = GodotFrames()
        try await frames.next()
        let start = currentFrame()
        try await frames.wait(seconds: 0.000_001)
        assertGreaterThan(currentFrame(), start)
    }

    /// "`wait(seconds:)` // process time, scaled by Engine.timeScale"
    @GodotMainActor
    public func testWaitSecondsAppliesTimeScale() async throws {
        let frames = GodotFrames()
        let saved = Engine.timeScale
        Engine.timeScale = 10
        defer { Engine.timeScale = saved }
        // The new scale applies from the next frame.
        try await frames.wait(frames: 2)
        let start = Time.getTicksMsec()
        try await frames.wait(seconds: 3)
        let elapsed = Int(Time.getTicksMsec() - start)
        GD.print("[doc] wait(seconds: 3) at timeScale 10 took \(elapsed) ms")
        assertLessThan(elapsed, 1500, "3 scaled seconds are about 300 ms")
        assertGreaterThan(elapsed, 150)
    }

    /// "A `GodotFrames()` value that has no owner advances on each frame, also while the
    /// scene tree is paused", and waits with an owner do not.
    @GodotMainActor
    public func testPausedTree() async throws {
        let tree = try tree()
        let pausable = try add(Node())
        let always = try add(Node())
        always.processMode = .always
        let probe = DocProbe()
        let pausableTasks = GodotTasks(owner: pausable)
        let alwaysTasks = GodotTasks(owner: always)
        pausableTasks.run("p") { frames in
            try await frames.waitUntil { probe.armed }
            probe.events.append("pausable")
        }
        alwaysTasks.run("a") { frames in
            try await frames.waitUntil { probe.armed }
            probe.events.append("always")
        }
        try await waitFrames(2)

        tree.paused = true
        probe.armed = true
        let start = currentFrame()
        do {
            try await GodotFrames().wait(frames: 3)
        } catch {
            tree.paused = false
            throw error
        }
        let advanced = currentFrame() - start
        let eventsWhilePaused = probe.events
        tree.paused = false

        assertGreaterThanOrEqual(advanced, 3, "waits with no owner advance while the tree is paused")
        assertEqual(eventsWhilePaused, ["always"], "only the owner that can process advanced")
        try await waitUntil("the pausable task to finish") { probe.events.count == 2 }
        pausable.queueFree()
        always.queueFree()
    }

    // MARK: Waits that follow a node

    /// "After the owner is freed, the wait throws `CancellationError`."
    @GodotMainActor
    public func testFramesWithAnOwnerThrowAfterTheOwnerIsFreed() async throws {
        let owner = try add(Node())
        let frames = GodotFrames(owner: owner)
        try await frames.next()
        owner.queueFree()
        let start = currentFrame()
        do {
            try await frames.wait(frames: 30)
            fail("the wait finished")
        } catch is CancellationError {
            GD.print("[doc] owner wait threw \(currentFrame() - start) frame(s) after queueFree")
            assertLessThanOrEqual(currentFrame() - start, 2, "it throws soon after the owner is freed")
        }
    }

    /// "The `emitted` property of a signal ... resumes in all owner states."
    @GodotMainActor
    public func testEmittedResumesWhileTheOwnerCannotProcess() async throws {
        let owner = try add(Node())
        let other = Node()
        let probe = DocProbe()
        let tasks = GodotTasks(owner: owner)
        tasks.run("signal") { _ in
            try await other.renamed.emitted
            probe.events.append("resumed")
        }
        try await waitUntil("the task to connect") {
            other.getSignalConnectionList(signal: "renamed").count == 1
        }
        owner.processMode = .disabled
        other.renamed.emit()
        try await waitFrames(3)
        assertEqual(probe.events, ["resumed"], "plain emitted does not wait for the owner")
        other.queueFree()
        owner.queueFree()
    }

    // MARK: GodotTasks rules

    /// "`isRunning` tells you if a task with a given name is in progress", from the call
    /// to `run`, before the first run of the body.
    @GodotMainActor
    public func testIsRunningBeforeTheFirstRun() async throws {
        let owner = try add(Node())
        let probe = DocProbe()
        let tasks = GodotTasks(owner: owner)
        tasks.run("x") { _ in
            probe.events.append("ran")
        }
        assertTrue(tasks.isRunning("x"))
        assertEqual(probe.events, [], "the body did not run yet")
        try await waitUntil("the task to finish") { !tasks.isRunning("x") }
        assertEqual(probe.events, ["ran"])
        owner.queueFree()
    }

    /// "A cancelled task stops at its current wait, which throws `CancellationError`.
    /// Catch this error only if you must clean up."
    @GodotMainActor
    public func testACancelledTaskCanCleanUp() async throws {
        let owner = try add(Node())
        let probe = DocProbe()
        let tasks = GodotTasks(owner: owner)
        tasks.run("x") { frames in
            do {
                try await frames.waitUntil { false }
            } catch is CancellationError {
                probe.events.append("cleanup")
                throw CancellationError()
            }
            probe.events.append("continued")
        }
        try await waitFrames(2)
        tasks.cancel("x")
        try await waitFrames(2)
        assertEqual(probe.events, ["cleanup"])
        owner.queueFree()
    }

    /// "A task that is in progress keeps its `GodotTasks` object alive. Thus, the release
    /// of your reference to the object does not cancel its tasks."
    @GodotMainActor
    public func testReleasingGodotTasksDoesNotCancelItsTasks() async throws {
        let owner = try add(Node())
        let probe = DocProbe()
        var tasks: GodotTasks? = GodotTasks(owner: owner)
        weak let weakTasks = tasks
        tasks?.run("x") { frames in
            probe.events.append("started")
            do {
                try await frames.waitUntil { probe.armed }
            } catch is CancellationError {
                probe.events.append("cancelled")
                throw CancellationError()
            }
            probe.events.append("finished")
        }
        try await waitUntil("the task to start") { probe.events == ["started"] }
        tasks = nil
        try await waitFrames(3)
        assertEqual(probe.events, ["started"], "the task continues to wait")
        assertNotNil(weakTasks, "the task keeps the GodotTasks object alive")
        probe.armed = true
        try await waitUntil("the task to finish") { probe.events.count == 2 }
        assertEqual(probe.events, ["started", "finished"])
        try await waitFrames(2)
        assertNil(weakTasks, "the object is released after its last task ends")
        owner.queueFree()
    }

    // MARK: Timing

    /// "On Godot 4.5 and later, jobs queued during `_process` run after `_process`, in
    /// the same frame."
    @GodotMainActor
    public func testAJobQueuedDuringProcessRunsInTheSameFrame() async throws {
        let probe = DocProbe()
        let node = try add(ProcessHookNode())
        node.onProcess = {
            guard probe.emitFrame == nil else { return }
            probe.emitFrame = currentFrame()
            probe.emitProcessCount = node.processCount
            Task { @GodotMainActor in
                probe.resumeFrame = currentFrame()
                probe.resumeProcessCount = node.processCount
            }
        }
        try await waitUntil("the job to run") { probe.resumeFrame != nil }
        node.onProcess = nil
        let frames = (probe.resumeFrame ?? 0) - (probe.emitFrame ?? 0)
        let processCalls = (probe.resumeProcessCount ?? 0) - (probe.emitProcessCount ?? 0)
        GD.print("[doc] job queued in _process: ran \(frames) frame(s) later, after \(processCalls) more _process call(s)")
        assertEqual(processCalls, 0, "the job ran before the next _process")
        if hasMainLoopCallbacks() {
            assertEqual(frames, 0, "the job ran in the frame that queued it")
        } else {
            assertEqual(frames, 1, "the job ran at the start of the next frame")
        }
        node.queueFree()
    }

    /// "If other code emits the signal, for example `_process` ... the task resumes after
    /// the `_process` calls of that frame on Godot 4.5 and later. On earlier versions, it
    /// resumes at the start of the next frame."
    @GodotMainActor
    public func testASignalEmittedFromProcessResumesInTheSameFrame() async throws {
        let probe = DocProbe()
        let node = try add(ProcessHookNode())
        let emitter = Node()
        node.onProcess = {
            guard probe.armed, probe.emitFrame == nil else { return }
            probe.emitFrame = currentFrame()
            probe.emitProcessCount = node.processCount
            emitter.renamed.emit()
        }
        let task = Task { @GodotMainActor in
            try await emitter.renamed.emitted
            probe.resumeFrame = currentFrame()
            probe.resumeProcessCount = node.processCount
        }
        try await waitUntil("the task to connect") {
            emitter.getSignalConnectionList(signal: "renamed").count == 1
        }
        probe.armed = true
        try await waitUntil("the task to resume") { probe.resumeFrame != nil }
        try await task.value
        node.onProcess = nil
        let frames = (probe.resumeFrame ?? 0) - (probe.emitFrame ?? 0)
        let processCalls = (probe.resumeProcessCount ?? 0) - (probe.emitProcessCount ?? 0)
        GD.print("[doc] signal emitted in _process: resumed \(frames) frame(s) later, after \(processCalls) more _process call(s)")
        assertEqual(processCalls, 0, "the task resumed before the next _process")
        if hasMainLoopCallbacks() {
            assertEqual(frames, 0, "the task resumed in the frame of the emission")
        } else {
            assertEqual(frames, 1, "the task resumed at the start of the next frame")
        }
        emitter.queueFree()
        node.queueFree()
    }

    /// "If code that runs on `GodotMainActor` emits a signal, a task that waits for that
    /// signal resumes in the same run of jobs."
    @GodotMainActor
    public func testASignalEmittedOnTheActorResumesBeforeProcess() async throws {
        let probe = DocProbe()
        let node = try add(ProcessHookNode())
        let emitter = Node()
        let task = Task { @GodotMainActor in
            try await emitter.renamed.emitted
            probe.resumeFrame = currentFrame()
            probe.resumeProcessCount = node.processCount
        }
        try await waitUntil("the task to connect") {
            emitter.getSignalConnectionList(signal: "renamed").count == 1
        }
        // At the start of a frame, before _process.
        try await GodotFrames().next()
        let emitFrame = currentFrame()
        let emitProcessCount = node.processCount
        emitter.renamed.emit()
        try await waitUntil("the task to resume") { probe.resumeFrame != nil }
        try await task.value
        assertEqual(probe.resumeFrame, emitFrame, "resumed in the same frame")
        assertEqual(probe.resumeProcessCount, emitProcessCount, "resumed before that frame's _process")
        emitter.queueFree()
        node.queueFree()
    }
}
