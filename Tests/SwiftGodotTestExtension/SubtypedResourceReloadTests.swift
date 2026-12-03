import SwiftGodot
@_spi(SwiftGodotRuntimePrivate) import SwiftGodotRuntime

@Godot
final class ReloadProbeResource: Resource {
    @Export var label: String = ""
    @Export var count: Int = 0
    /// State that only the Swift object holds. Godot cannot restore it.
    var swiftOnly: Int = 0
}

@SwiftGodotTestSuite
final class SubtypedResourceReloadTests {
    public static var registeredTypes: [Object.Type] {
        []
    }

    private func save(_ path: String) {
        do {
            let seed = ReloadProbeResource()
            seed.label = "hello"
            seed.count = 7
            assertEqual(ResourceSaver.save(resource: seed, path: path), .ok)
        }
        releasePendingObjects()
    }

    private func id(_ object: Object) -> Int64 {
        Int64(bitPattern: UInt64(object.getInstanceId()))
    }

    /// T1. Each load is dropped immediately. No flush between the loads.
    public func testReloadOfDroppedSubtypedResourceKeepsData() {
        let path = "user://swiftgodot-reload-t1.tres"
        save(path)
        for i in 0 ..< 3 {
            let loaded = ResourceLoader.load(path: path) as? ReloadProbeResource
            assertNotNil(loaded, "load \(i) must return ReloadProbeResource")
            assertEqual(loaded?.label, "hello", "load \(i): label")
            assertEqual(loaded?.count, 7, "load \(i): count")
        }
        releasePendingObjects()
    }

    /// T2. Same as T1, with a flush between the loads.
    public func testReloadWithFlushBetweenLoads() {
        let path = "user://swiftgodot-reload-t2.tres"
        save(path)
        for i in 0 ..< 3 {
            do {
                let loaded = ResourceLoader.load(path: path) as? ReloadProbeResource
                assertEqual(loaded?.label, "hello", "load \(i): label")
                assertEqual(loaded?.count, 7, "load \(i): count")
            }
            releasePendingObjects()
        }
    }

    /// T3. A dropped resource leaves ResourceCache before the queued release runs.
    public func testDroppedSubtypedResourceLeavesCacheImmediately() {
        let path = "user://swiftgodot-reload-t3.tres"
        save(path)
        do {
            let loaded = ResourceLoader.load(path: path) as? ReloadProbeResource
            assertNotNil(loaded)
            assertTrue(ResourceLoader.hasCached(path: path), "A live resource must be in ResourceCache")
        }
        assertFalse(ResourceLoader.hasCached(path: path), "A resource with a dead wrapper must not stay in ResourceCache")
        releasePendingObjects()
    }

    /// T4. A dropped resource is freed at the flush. This fails if a reference leaks.
    public func testDroppedSubtypedResourceIsFreed() {
        let path = "user://swiftgodot-reload-t4.tres"
        save(path)
        var firstId: Int64 = 0
        do {
            guard let loaded = ResourceLoader.load(path: path) as? ReloadProbeResource else {
                fail("load must return ReloadProbeResource")
                return
            }
            firstId = id(loaded)
            assertEqual(loaded.getReferenceCount(), 1, "Only the Swift wrapper must own the resource")
        }
        releasePendingObjects()
        assertFalse(GD.isInstanceIdValid(id: firstId), "A dropped resource must be freed at the flush")
    }

    /// T5. A reload before the flush gives a new native object. The old one is freed at the flush.
    public func testReloadBeforeFlushGivesNewNativeObject() {
        let path = "user://swiftgodot-reload-t5.tres"
        save(path)
        var firstId: Int64 = 0
        do {
            guard let first = ResourceLoader.load(path: path) as? ReloadProbeResource else {
                fail("first load failed")
                return
            }
            firstId = id(first)
        }
        guard let second = ResourceLoader.load(path: path) as? ReloadProbeResource else {
            fail("second load failed")
            return
        }
        assertNotEqual(id(second), firstId, "The reload must not reuse the native object of the dead wrapper")
        assertEqual(second.label, "hello")
        assertEqual(second.resourcePath, path, "The new object must own the path")
        releasePendingObjects()
        assertFalse(GD.isInstanceIdValid(id: firstId), "The first object must be freed at the flush")
        assertTrue(GD.isInstanceIdValid(id: id(second)), "The second object must stay alive")
        assertEqual(second.getReferenceCount(), 1)
        assertTrue(ResourceLoader.hasCached(path: path), "The second object must stay in ResourceCache")
    }

    /// T6. While Swift holds the resource, each load returns the same wrapper and the count stays at 1.
    public func testHeldSubtypedResourceKeepsIdentityAndState() {
        let path = "user://swiftgodot-reload-t6.tres"
        save(path)
        var heldId: Int64 = 0
        do {
            guard let held = ResourceLoader.load(path: path) as? ReloadProbeResource else {
                fail("load failed")
                return
            }
            heldId = id(held)
            held.swiftOnly = 42
            for _ in 0 ..< 100 {
                let again = ResourceLoader.load(path: path)
                assertTrue(again === held, "A cached load must return the live wrapper")
            }
            assertEqual(held.swiftOnly, 42)
            assertEqual(held.getReferenceCount(), 1, "Repeated cached loads must not leak references")
        }
        releasePendingObjects()
        assertFalse(GD.isInstanceIdValid(id: heldId), "The resource must be freed after the drop and the flush")
    }

    /// T7. Godot releases the last reference that is not the wrapper's. The wrapper then dies
    /// inside Godot's `unreference` callback. A load in the same frame must give correct data.
    public func testReloadAfterGodotReleasesLastReference() {
        let path = "user://swiftgodot-reload-t7.tres"
        save(path)
        let preloader = ResourcePreloader()
        defer {
            preloader.queueFree()
        }

        var firstId: Int64 = 0
        do {
            guard let loaded = ResourceLoader.load(path: path) as? ReloadProbeResource else {
                fail("load failed")
                return
            }
            firstId = id(loaded)
            preloader.addResource(name: "probe", resource: loaded)
        }
        // Only the wrapper's reference and the preloader's reference remain. Swift holds no variable.
        assertTrue(GD.isInstanceIdValid(id: firstId))
        preloader.removeResource(name: "probe")

        guard let again = ResourceLoader.load(path: path) as? ReloadProbeResource else {
            fail("reload failed")
            return
        }
        assertEqual(again.label, "hello")
        assertEqual(again.count, 7)
        assertNotEqual(id(again), firstId)
        releasePendingObjects()
        assertFalse(GD.isInstanceIdValid(id: firstId), "The first object must be freed at the flush")
    }

    /// T8. A resource that Godot holds keeps its wrapper and its Swift state when Swift drops its variable.
    public func testGodotHeldSubtypedResourceKeepsSwiftState() {
        let path = "user://swiftgodot-reload-t8.tres"
        save(path)
        let preloader = ResourcePreloader()
        defer {
            preloader.queueFree()
        }

        do {
            guard let loaded = ResourceLoader.load(path: path) as? ReloadProbeResource else {
                fail("load failed")
                return
            }
            loaded.swiftOnly = 99
            preloader.addResource(name: "probe", resource: loaded)
        }
        releasePendingObjects()
        assertTrue(ResourceLoader.hasCached(path: path), "A resource that Godot holds must stay in ResourceCache")
        guard let again = ResourceLoader.load(path: path) as? ReloadProbeResource else {
            fail("reload failed")
            return
        }
        assertEqual(again.swiftOnly, 99, "The Swift object must be the same one")
        assertEqual(again.getReferenceCount(), 2, "The wrapper and the preloader must be the only owners")
        preloader.removeResource(name: "probe")
    }
}
