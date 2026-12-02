//
//  WrappedTests.swift
//
//
//  Created by Mikhail Tishin on 18.11.2023.
//


import SwiftGodot
@_spi(SwiftGodotRuntimePrivate) import SwiftGodotRuntime

@SwiftGodotTestSuite
final class WrappedTests {
    public static var registeredTypes: [Object.Type] {
        return [SubtypedNode.self]
    }

    // Note: testRetain was removed as it relied on the embedded GodotRuntime.getScene()
    // which is not available in the new external Godot test architecture.
    // This test needs to be reimplemented using the scene tree available in the running Godot instance.

    public func testTopologicalSort() {
        class A: Object {
        }

        class B: A {
        }

        class C: B {
        }

        class D: C {
        }

        class E: D {
        }

        let expected = [A.self, B.self, C.self, D.self, E.self].map {
            ObjectIdentifier($0)
        }

        let output = [C.self, E.self, D.self, A.self, B.self]
            .topologicallySorted()
            .map { ObjectIdentifier($0) }

        assertEqual(expected, output)
    }

    public func testMismatchedAsObjectDoesNotPoisonUnwrappedNode() {
        let parent = Node()
        defer {
            parent.queueFree()
        }

        guard let childVariant = ClassDB.instantiate(class: "Area3D") else {
            fail("ClassDB.instantiate(\"Area3D\") returned nil")
            return
        }

        // Attach via Variant call so the native Area3D has no Swift wrapper yet.
        _ = parent.call(method: "add_child", childVariant)

        // Probing an unwrapped Node as unrelated or narrower types must return nil
        // and must not cache a wrong-type wrapper in liveFrameworkObjects.
        assertNil(childVariant.asObject(Resource.self), "Area3D must not unwrap as Resource")
        assertNil(childVariant.asObject(Camera3D.self), "Area3D must not unwrap as Camera3D")
        assertNil(childVariant.asObject(SubtypedNode.self), "Area3D must not unwrap as SubtypedNode")

        // Reading back through TypedArray<Node?> (as Node.getChildren() does) must succeed
        // and produce the concrete Area3D wrapper.
        let children = parent.getChildren(includeInternal: true)
        guard children.count == 1 else {
            childVariant.asObject(Node.self)?.queueFree()
            fail("Expected 1 child after add_child, got \(children.count)")
            return
        }
        let child = children[0]
        assertTrue(child is Area3D, "Expected Area3D from getChildren(), got \(String(describing: child))")
    }

    public func testMismatchedAsObjectDoesNotPoisonUnwrappedResource() {
        guard let resourceVariant = ClassDB.instantiate(class: "Resource") else {
            fail("ClassDB.instantiate(\"Resource\") returned nil")
            return
        }

        assertNil(resourceVariant.asObject(Node.self), "Resource must not unwrap as Node")

        let resource = resourceVariant.asObject(Resource.self)
        assertNotNil(resource, "Resource must still unwrap as Resource after failed Node probe")
    }

    public func testRepeatedApiReturnKeepsReferenceCount() {
        let sprite = Sprite2D()
        defer {
            sprite.queueFree()
        }

        let texture = GradientTexture2D()
        sprite.texture = texture
        let expected = texture.getReferenceCount()

        // Each read returns the existing wrapper and must not keep the return slot reference.
        let first = sprite.texture
        let second = sprite.texture
        assertTrue(first === texture, "The property read must return the existing wrapper")
        assertTrue(second === texture, "The property read must return the existing wrapper")
        assertEqual(
            texture.getReferenceCount(),
            expected,
            "A repeated .godotApiReturn must not add native references"
        )
    }

    public func testUnadoptedApiReturnReleasesRefCounted() {
        let initial = Resource()
        guard let handle = initial.handle else {
            fail("Resource must have a valid native handle")
            return
        }

        // Hold one reference for the caller plus one simulating an owned API return slot.
        _ = initial.reference()
        assertEqual(initial.getReferenceCount(), 2)

        // Detach the Swift wrapper so `getOrInitSwiftObject` takes the unwrapped path.
        gi.object_free_instance_binding(handle, extensionInterface.getLibrary())
        assertNil(initial.handle, "Detaching the instance binding must clear the old wrapper handle")

        let mismatched: Texture2D? = getOrInitSwiftObject(nativeHandle: handle, ownership: .godotApiReturn)
        assertNil(mismatched, "Resource must not unwrap as Texture2D")

        // Adopt the remaining reference so the wrapper frees it cleanly on deinit.
        guard let adopted: Resource = getOrInitSwiftObject(nativeHandle: handle, ownership: .godotApiReturn) else {
            fail("Expected Resource wrapper after failed Texture2D unwrap")
            return
        }
        assertEqual(
            adopted.getReferenceCount(),
            1,
            "Unadopted .godotApiReturn must release its extra native reference"
        )
    }
}

@Godot
class SubtypedNode: Node { }

final class ReferenceChecker {
    weak var reference: AnyObject?

    func assertDisposed (file: StaticString = #file, line: UInt = #line) {
        assertTrue (reference == nil, "Object was not disposed", file: file, line: line)
    }
}

@Godot
class DuplicateClassTestNode: Node {
    @Callable
    func duplicateRegistrationProbe() -> Int {
        return 1
    }
}

@Godot
class DuplicateClassProbeNode: Node {
    @Callable
    func probe() -> Int {
        return 2
    }
}

@SwiftGodotTestSuite
final class DuplicateClassRegistrationTests {
    var duplicateClassNames: [StringName] = []

    public func testDuplicateClassNameIsDetected() {
        register(type: DuplicateClassTestNode.self)
        defer { unregister(type: DuplicateClassTestNode.self) }

        let old = duplicateClassNameDetected
        defer { duplicateClassNameDetected = old }

        duplicateClassNameDetected = { [weak self] name, type in
            self?.duplicateClassNames.append(name)
        }

        register(
            type: StringName("DuplicateClassTestNode"),
            parent: StringName("Node"),
            type: DuplicateClassProbeNode.self
        )

        assertEqual(duplicateClassNames, ["DuplicateClassTestNode"])
        assertTrue(ClassDB.classExists(class: "DuplicateClassTestNode"))
        assertTrue(registeredUserType(named: "DuplicateClassTestNode") === DuplicateClassTestNode.self)
    }
}
