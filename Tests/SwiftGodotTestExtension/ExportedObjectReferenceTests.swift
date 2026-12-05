//
//  ExportedObjectReferenceTests.swift
//
//

import SwiftGodot
@_spi(SwiftGodotRuntimePrivate) import SwiftGodotRuntime

/// Godot setting an exported object property (loading a resource file, the inspector, `set(property:)`,
/// `duplicate()`) must not leave native references behind: the Swift wrapper already holds the only one
/// SwiftGodot needs, so a value cleared from Swift has to be back to the references it had before.
@SwiftGodotTestSuite
final class ExportedObjectReferenceTests {
    public static var registeredTypes: [Object.Type] {
        []
    }

    public func testGodotSetThenSwiftClearReleasesReference() {
        let texture = GradientTexture2D()
        let baseline = texture.getReferenceCount()
        let holder = ExportedTextureHolder()

        holder.set(property: "texture", value: Variant(texture))
        assertTrue(holder.texture === texture, "Godot's set must store the existing wrapper")

        holder.texture = nil
        assertEqual(texture.getReferenceCount(), baseline, "Clearing from Swift must leave no native reference behind")
    }

    public func testGodotReplaceReleasesBothValues() {
        let first = GradientTexture2D()
        let second = GradientTexture2D()
        let firstBaseline = first.getReferenceCount()
        let secondBaseline = second.getReferenceCount()
        let holder = ExportedTextureHolder()

        holder.set(property: "texture", value: Variant(first))
        holder.set(property: "texture", value: Variant(second))
        assertEqual(first.getReferenceCount(), firstBaseline, "The replaced value must get its reference back")

        holder.set(property: "texture", value: nil)
        assertEqual(second.getReferenceCount(), secondBaseline, "Godot clearing the value must leave no reference behind")
    }

    public func testLoadedValueHasOnlyItsWrapperReference() {
        let path = "user://swiftgodot-exported-object-reference.tres"
        do {
            let seed = ExportedTextureHolder()
            seed.texture = GradientTexture2D()
            assertEqual(ResourceSaver.save(resource: seed, path: path), .ok)
        }
        releasePendingObjects()

        guard let loaded = ResourceLoader.load(path: path, cacheMode: .ignoreDeep) as? ExportedTextureHolder,
              let texture = loaded.texture else {
            fail("load must return an ExportedTextureHolder with its texture")
            return
        }
        releasePendingObjects()
        assertEqual(texture.getReferenceCount(), 1, "Only the Swift wrapper may hold the loaded texture")
    }

    public func testDuplicateSharesValueWithoutExtraReference() {
        let texture = GradientTexture2D()
        let baseline = texture.getReferenceCount()
        let holder = ExportedTextureHolder()
        holder.texture = texture

        guard let copy = holder.duplicate() as? ExportedTextureHolder else {
            fail("duplicate() must return an ExportedTextureHolder")
            return
        }
        assertTrue(copy.texture === texture, "A shallow duplicate must share the texture")

        copy.texture = nil
        holder.texture = nil
        assertEqual(texture.getReferenceCount(), baseline, "Duplicating must leave no native reference behind")
    }
}

@Godot
class ExportedTextureHolder: Resource {
    @Export var texture: GradientTexture2D?
}
