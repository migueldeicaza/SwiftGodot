//
//  ConcurrencyAssumptionTests.swift
//  SwiftGodotTestExtension
//
//  Checks the Swift runtime behaviors that `GodotMainActor` and `emitted` rely on, so a
//  toolchain change that breaks one of them fails here first.
//

import SwiftGodot
import SwiftGodotTestMacros

private func isGodotMainThread() -> Bool {
    OS.getThreadCallerId() == OS.getMainThreadId()
}

/// Runs `withTaskCancellationHandler` from a `nonisolated(nonsending)` function, as
/// `awaitOneShotSignal` does, and reports where the function continues after it.
///
/// Where the operation closure itself runs is not checked: up to Swift 6.3 it runs on the
/// global executor, so `awaitOneShotSignal` must not depend on it.
private nonisolated(nonsending) func threadAfterHandlerFromNonsending() async -> Bool {
    await withTaskCancellationHandler {
        await Task.yield()
    } onCancel: {
    }
    return isGodotMainThread()
}

@SwiftGodotTestSuite
final class ConcurrencyAssumptionTests {
    /// `withTaskCancellationHandler`'s operation runs on the caller's actor when called
    /// from code isolated to it.
    @GodotMainActor
    public func testCancellationHandlerOperationRunsOnTheCallersActor() async {
        let onMain = await withTaskCancellationHandler {
            isGodotMainThread()
        } onCancel: {
        }
        assertTrue(onMain, "operation closure left Godot's main thread")
    }

    /// A `nonisolated(nonsending)` function is back on the caller's actor after the handler
    /// returns: the case `emitted` relies on to disconnect from the caller's actor.
    @GodotMainActor
    public func testNonsendingFunctionContinuesOnTheCallersActorAfterCancellationHandler() async {
        let onMain = await threadAfterHandlerFromNonsending()
        assertTrue(onMain, "the function continued off Godot's main thread")
    }

    /// ...and stays there after suspending inside it.
    @GodotMainActor
    public func testCancellationHandlerOperationStaysOnTheActorAcrossASuspension() async throws {
        let onMain = try await withTaskCancellationHandler {
            try await GodotFrames().next()
            return isGodotMainThread()
        } onCancel: {
        }
        assertTrue(onMain, "operation closure resumed off Godot's main thread")
    }
}
