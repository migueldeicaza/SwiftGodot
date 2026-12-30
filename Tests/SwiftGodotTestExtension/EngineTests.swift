//
//  EngineTests.swift
//  SwiftGodotTestExtension
//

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

    /// A RefCounted wrapper that dies releases its native reference on a deferred call, so Godot keeps the object
    /// alive a little longer. Wrapping it again in that window used to replace the binding Godot had recorded, freeing
    /// it while Godot still passed it to the reference callbacks. The new wrapper must reuse the recorded binding.
    public func testRewrappingAnObjectWhoseWrapperDiedKeepsItsBinding() {
        var instanceId: UInt = 0
        do {
            let first = RefCounted()
            instanceId = first.getInstanceId()
        }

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

    public func testGodotVersionMatchesEngineVersionInfo() {
        let info = Engine.getVersionInfo()
        guard let major = info["major"].flatMap({ Int.fromVariant($0) }),
              let minor = info["minor"].flatMap({ Int.fromVariant($0) }),
              let patch = info["patch"].flatMap({ Int.fromVariant($0) }) else {
            fail("Engine.getVersionInfo() did not contain major/minor/patch")
            return
        }

        assertEqual(Int(godotVersion.major), major, "godotVersion.major must match Engine.getVersionInfo()")
        assertEqual(Int(godotVersion.minor), minor, "godotVersion.minor must match Engine.getVersionInfo()")
        assertEqual(Int(godotVersion.patch), patch, "godotVersion.patch must match Engine.getVersionInfo()")
        assertTrue(godotVersion >= .v4_4, "Detected Godot version should be at least 4.4")
    }
}
