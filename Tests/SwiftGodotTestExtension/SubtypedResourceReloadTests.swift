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
}
