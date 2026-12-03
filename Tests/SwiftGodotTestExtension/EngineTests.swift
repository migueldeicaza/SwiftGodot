//
//  EngineTests.swift
//  SwiftGodotTestExtension
//

import Foundation
import SwiftGodot
@_spi(SwiftGodotRuntimePrivate) import SwiftGodotRuntime

@SwiftGodotTestSuite
final class EngineTests {
    public func testSingletonBindingIsRenewedAfterReload() {
        for _ in 0..<3 {
            let previous = OS.shared
            guard let handle = previous.handle else {
                fail("OS must have a valid binding before reload")
                return
            }

            // GDExtension::clear_instance_bindings uses this call during reload.
            // The native singleton stays alive; only its Swift binding is freed.
            gi.object_free_instance_binding(
                UnsafeMutableRawPointer(mutating: handle),
                extensionInterface.getLibrary()
            )
            assertNil(previous.handle, "Reload must invalidate the previous wrapper")

            let current = OS.shared
            guard current.handle != nil else {
                fail("Singleton access must create a new binding after reload")
                return
            }
            assertTrue(current.handle == handle, "Reload must retain the native singleton")
            assertFalse(current === previous, "Singleton access must replace the invalid wrapper")
            assertTrue(OS.hasEnvironment(variable: "PATH"), "OS methods must work after reload")
            assertTrue(OS.hasFeature(tagName: "editor"), "The runtime registration check must work after reload")
        }
    }

    /// A RefCounted wrapper that dies off Godot's main thread releases its native reference on a deferred call, so
    /// Godot keeps the object alive a little longer. Wrapping it again in that window used to replace the binding Godot
    /// had recorded, freeing it while Godot still passed it to the reference callbacks. The new wrapper must reuse the
    /// recorded binding.
    public func testRewrappingAnObjectWhoseWrapperDiedKeepsItsBinding() {
        let holder = WrapperHolder(RefCounted())
        let instanceId = holder.object?.getInstanceId() ?? 0
        // On the main thread the release happens in the deinit, leaving no window.
        let released = DispatchSemaphore(value: 0)
        Thread {
            holder.object = nil
            released.signal()
        }.start()
        released.wait()

        guard let again = GD.instanceFromId(instanceId: Int64(bitPattern: UInt64(instanceId))) as? RefCounted,
              let handle = again.handle else {
            fail("The object must still be alive until its deferred release")
            return
        }
        guard let binding = gi.object_get_instance_binding(
            UnsafeMutableRawPointer(mutating: handle),
            extensionInterface.getLibrary(),
            nil
        ) else {
            fail("The object must still have this runtime's binding")
            return
        }
        let reference = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()
        assertTrue(reference.value === again, "The binding Godot holds must refer to the new wrapper")
    }

    public func testGetMainLoopCanBeCastToSceneTree() {
        guard let sceneTree = Engine.getMainLoop() as? SceneTree else {
            fail("Expected Engine.getMainLoop() to return a SceneTree")
            return
        }

        assertNotNil(sceneTree.root, "SceneTree should expose the root window")
    }
}

/// Hands a wrapper to another thread, to drop its last reference there.
private final class WrapperHolder: @unchecked Sendable {
    var object: RefCounted?

    init(_ object: RefCounted) {
        self.object = object
    }
}
