//
//  LifecycleTests.swift
//  SwiftGodot
//
//  Created by Miguel de Icaza on 8/8/24.
//



import SwiftGodot

@Godot
final class SubtypedStressResource: Resource {
    var tag: Int = 0
}

@SwiftGodotTestSuite
final class LifecycleTests {
    public static var registeredTypes: [Object.Type] {
        [SubtypedStressResource.self]
    }
    /// Checks memory leaks of Resource objects, this tests the Resource codepath
    public func testFreeResource() {
        func createImageAndGetId () -> Int64 {
            let img = Image()
            let id = Int64(bitPattern: UInt64(img.getInstanceId()))
            assertTrue (GD.isInstanceIdValid(id: id), "Image was supposed to be alive")
            return id
        }
        let id = createImageAndGetId()
        releasePendingObjects()
        assertFalse (GD.isInstanceIdValid(id: id), "Expected image to be disposed")
    }

    /// Checks memory leaks of Resource objects, this tests the non-Resource, non-Node codepath
    public func testFreeObjects() {
        func createTimerAndGetId () -> Int64 {
            let img = UndoRedo()
            let id = Int64(bitPattern: UInt64(img.getInstanceId()))
            assertTrue (GD.isInstanceIdValid(id: id), "Timer was supposed to be alive")
            img.free()
            return id
        }
        let id = createTimerAndGetId()
        assertFalse (GD.isInstanceIdValid(id: id), "Expected timer to be disposed")
    }

    public func testDuplicateReturnedResourceKeepsSingleNativeReference() {
        let original = StyleBoxFlat()
        guard let duplicate = original.duplicate() as? StyleBoxFlat else {
            fail("duplicate() should return a StyleBoxFlat")
            return
        }

        assertEqual(duplicate.getReferenceCount(), 1, "duplicate() should surface a single owned native reference")
    }

    public func testEngineReturnedFileAccessKeepsSingleNativeReference() {
        let testPath = "user://swiftgodot-engine-returned-refcount.txt"

        guard let writer = FileAccess.open(path: testPath, flags: .write) else {
            fail("Expected to open a writable FileAccess")
            return
        }
        assertEqual(writer.getReferenceCount(), 1, "FileAccess.open() should not add an extra native reference")
        _ = writer.storeString("ok")
        writer.close()

        guard let reader = FileAccess.open(path: testPath, flags: .read) else {
            fail("Expected to open a readable FileAccess")
            return
        }
        assertEqual(reader.getReferenceCount(), 1, "Reopened FileAccess should also surface a single native reference")
        reader.close()
    }

    public func testRepeatedApiReturnOnGodotOriginatedResourceFreesCleanly() {
        let sprite = Sprite2D()
        defer {
            sprite.queueFree()
        }

        // Create and attach an ImageTexture without creating a Swift wrapper first.
        do {
            guard let texVariant = ClassDB.instantiate(class: "ImageTexture") else {
                fail("ClassDB.instantiate(\"ImageTexture\") returned nil")
                return
            }
            _ = sprite.call(method: "set_texture", texVariant)
        }

        var textureId: Int64 = 0
        do {
            guard let first = sprite.texture else {
                fail("Expected sprite.texture to return the Godot-created ImageTexture")
                return
            }
            textureId = Int64(bitPattern: UInt64(first.getInstanceId()))
            assertEqual(first.getReferenceCount(), 2, "First wrap should hold 1 ref for Godot plus 1 for Swift")

            // Interleave .godotApiReturn (property getter) and .borrowed (Variant unwrap).
            for _ in 0 ..< 500 {
                let viaApi = sprite.texture
                assertTrue(viaApi === first, "Repeated .godotApiReturn must return the existing wrapper")
                let viaVariant = sprite.get(property: "texture")?.asObject(Texture2D.self)
                assertTrue(viaVariant === first, "Interleaved .borrowed unwrap must return the existing wrapper")
            }
            assertEqual(
                first.getReferenceCount(),
                2,
                "Interleaved .godotApiReturn and .borrowed reads must keep refcount at 2"
            )
            sprite.texture = nil
            assertEqual(first.getReferenceCount(), 1, "Clearing sprite.texture must drop refcount to 1")
        }

        releasePendingObjects()
        assertFalse(
            GD.isInstanceIdValid(id: textureId),
            "ImageTexture must be freed once both Godot and Swift release it"
        )
    }

    public func testRepeatedApiReturnOnSubtypedResourcePreservesIdentityAndFreesCleanly() {
        let preloader = ResourcePreloader()
        defer {
            preloader.queueFree()
        }

        var resourceId: Int64 = 0
        do {
            let custom = SubtypedStressResource()
            custom.tag = 77
            resourceId = Int64(bitPattern: UInt64(custom.getInstanceId()))
            preloader.addResource(name: "custom", resource: custom)
            assertEqual(custom.getReferenceCount(), 2)

            for _ in 0 ..< 500 {
                guard let fetched = preloader.getResource(name: "custom") as? SubtypedStressResource else {
                    fail("Expected SubtypedStressResource from ResourcePreloader")
                    return
                }
                assertTrue(fetched === custom, "ResourcePreloader must return the same Swift subclass instance")
                assertEqual(fetched.tag, 77)
            }
            assertEqual(
                custom.getReferenceCount(),
                2,
                "Repeated .godotApiReturn on a user RefCounted subclass must not leak references"
            )
            preloader.removeResource(name: "custom")
            assertEqual(custom.getReferenceCount(), 1)
        }

        releasePendingObjects()
        assertFalse(
            GD.isInstanceIdValid(id: resourceId),
            "SubtypedStressResource must be freed once both Godot and Swift release it"
        )
    }

    public func testResourceCacheRepeatedLoadEvictsAndFreesCleanly() {
        let path = "user://swiftgodot-stress-resource-cache.tres"
        do {
            let seed = StyleBoxFlat()
            seed.borderWidthTop = 5
            let saveErr = ResourceSaver.save(resource: seed, path: path)
            assertEqual(saveErr, .ok, "ResourceSaver.save should succeed")
        }
        releasePendingObjects()

        var firstId: Int64 = 0
        do {
            guard let first = ResourceLoader.load(path: path) as? StyleBoxFlat else {
                fail("ResourceLoader.load should return StyleBoxFlat")
                return
            }
            firstId = Int64(bitPattern: UInt64(first.getInstanceId()))
            assertEqual(first.getReferenceCount(), 1, "Initial ResourceLoader.load must start at refcount 1")
            assertTrue(ResourceLoader.hasCached(path: path), "Loaded Resource should be in ResourceCache")

            // Repeated loads hit ResourceCache (rc 1 -> 2 -> unreference -> 1).
            for _ in 0 ..< 100 {
                let again = ResourceLoader.load(path: path)
                assertTrue(again === first, "Cached ResourceLoader.load must return the existing wrapper")
            }
            assertEqual(
                first.getReferenceCount(),
                1,
                "Repeated cached ResourceLoader.load must keep refcount at 1"
            )
        }

        // Because repeated loads did not leak references, `first` deinited cleanly at scope exit.
        // On engines with Resource.finalize(), deinit also evicts it from ResourceCache immediately.
        var secondId: Int64 = 0
        do {
            guard let second = ResourceLoader.load(path: path) as? StyleBoxFlat else {
                fail("Reloading Resource after dropping first wrapper should succeed")
                return
            }
            secondId = Int64(bitPattern: UInt64(second.getInstanceId()))
            releasePendingObjects()
            assertTrue(GD.isInstanceIdValid(id: secondId), "Reloaded Resource must survive pending flush")
            assertEqual(
                second.getReferenceCount(),
                1,
                "Reloaded Resource must settle at refcount 1 after flush"
            )

            for _ in 0 ..< 50 {
                let again = ResourceLoader.load(path: path)
                assertTrue(again === second)
            }
            assertEqual(second.getReferenceCount(), 1)
        }

        releasePendingObjects()
        assertFalse(
            GD.isInstanceIdValid(id: firstId),
            "First cached Resource must be freed once dropped and flushed"
        )
        assertFalse(
            GD.isInstanceIdValid(id: secondId),
            "Reloaded Resource must be freed once dropped and flushed"
        )
    }

    public func testRequiredResultRefCountedKeepsSingleNativeReference() {
        // Case 1: InputEventKey.xformedBy returns `self` via RequiredResult<InputEvent> (rc 1 -> 2 -> 1).
        var keyId: Int64 = 0
        do {
            let keyEvent = InputEventKey()
            keyEvent.keycode = .a
            keyId = Int64(bitPattern: UInt64(keyEvent.getInstanceId()))
            for _ in 0 ..< 100 {
                let transformed = keyEvent.xformedBy(xform: .identity)
                assertTrue(transformed === keyEvent, "InputEventKey.xformedBy should return self")
                assertEqual(
                    transformed.getReferenceCount(),
                    1,
                    "RequiredResult<InputEvent> returning self must keep refcount at 1"
                )
            }
        }
        releasePendingObjects()
        assertFalse(
            GD.isInstanceIdValid(id: keyId),
            "InputEventKey must be freed cleanly after repeated xformedBy calls"
        )

        // Case 2: InputEventMouseButton.xformedBy returns a new InputEventMouseButton each call.
        var lastMouseId: Int64 = 0
        do {
            let mouseEvent = InputEventMouseButton()
            for _ in 0 ..< 100 {
                let transformed = mouseEvent.xformedBy(xform: .identity)
                assertFalse(transformed === mouseEvent, "InputEventMouseButton.xformedBy should return a new instance")
                assertEqual(
                    transformed.getReferenceCount(),
                    1,
                    "RequiredResult<InputEvent> returning a new instance must keep refcount at 1"
                )
                lastMouseId = Int64(bitPattern: UInt64(transformed.getInstanceId()))
            }
        }
        releasePendingObjects()
        assertFalse(
            GD.isInstanceIdValid(id: lastMouseId),
            "Transformed InputEventMouseButton instances must be freed cleanly"
        )
    }

}
