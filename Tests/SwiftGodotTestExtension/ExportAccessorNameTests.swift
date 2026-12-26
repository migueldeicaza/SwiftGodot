//
//  ExportAccessorNameTests.swift
//  SwiftGodotTestExtension
//
//  The @Godot macro registers an @Export property's accessors as `swift_get_<name>` and
//  `swift_set_<name>`. Plain `get_<name>`/`set_<name>` would take the name of an inherited
//  engine method whenever the property shares a name with an engine property (`name` on a
//  Resource, `index` on a Node). Godot 4.8 refuses such a method, and the property then binds
//  to the inherited accessors, reading and writing `resource_name` instead of the Swift storage.
//  `@Export(accessors: .godot)` opts back into plain `get_<name>`/`set_<name>`, `.named(getter:setter:)` into any names.
//

import SwiftGodot

@Godot
private class ExportAccessorResource: Resource {
    @Export var name: String = "swift name"
}

@Godot
private class ExportAccessorNode: Node {
    @Export var index: Int = 42
}

@Godot
private class ExportGodotAccessorNode: Node {
    @Export(accessors: .godot) var runChance: Double = 0.5
    @Export(explicitName: "camera_3d", accessors: .godot) var camera3D: Double = 3
    @Export(explicitName: "include_delta", accessors: .named(getter: "is_delta_included", setter: "set_include_delta"))
    var includeDelta: Bool = false
}

@SwiftGodotTestSuite
final class ExportAccessorNameTests {
    public static var registeredTypes: [Object.Type] {
        return [ExportAccessorResource.self, ExportAccessorNode.self, ExportGodotAccessorNode.self]
    }

    public func testAccessorsArePrefixed() {
        let className = StringName("ExportAccessorResource")
        assertTrue(ClassDB.classHasMethod(class: className, method: "swift_get_name", noInheritance: true))
        assertTrue(ClassDB.classHasMethod(class: className, method: "swift_set_name", noInheritance: true))
        assertFalse(ClassDB.classHasMethod(class: className, method: "get_name", noInheritance: true))
    }

    /// `@Export(accessors: .godot)` registers Godot-style accessors, named after the property as Godot sees it;
    /// `.named` registers the names given.
    public func testGodotStyleAccessors() {
        let className = StringName("ExportGodotAccessorNode")
        assertTrue(ClassDB.classHasMethod(class: className, method: "get_run_chance", noInheritance: true))
        assertTrue(ClassDB.classHasMethod(class: className, method: "set_run_chance", noInheritance: true))
        assertFalse(ClassDB.classHasMethod(class: className, method: "swift_get_run_chance", noInheritance: true))
        assertTrue(ClassDB.classHasMethod(class: className, method: "get_camera_3d", noInheritance: true))
        assertTrue(ClassDB.classHasMethod(class: className, method: "set_camera_3d", noInheritance: true))

        let node = ExportGodotAccessorNode()
        _ = node.call(method: "set_run_chance", Variant(0.25))
        assertEqual(node.runChance, 0.25)
        assertEqual(node.call(method: "get_run_chance").flatMap { Double($0) }, 0.25)
        assertEqual(Double(node.get(property: "camera_3d")), 3)

        assertTrue(ClassDB.classHasMethod(class: className, method: "is_delta_included", noInheritance: true))
        _ = node.call(method: "set_include_delta", Variant(true))
        assertTrue(node.includeDelta)
        assertEqual(node.call(method: "is_delta_included").flatMap { Bool($0) }, true)
        node.queueFree()
    }

    public func testPropertyNamedLikeInheritedResourceAccessors() {
        let resource = ExportAccessorResource()
        resource.resourceName = "engine name"

        assertEqual(String(resource.get(property: "name")), "swift name")

        resource.set(property: "name", value: Variant("changed"))
        assertEqual(resource.name, "changed")
        assertEqual(resource.resourceName, "engine name")
    }

    public func testPropertyNamedLikeInheritedNodeMethod() {
        let node = ExportAccessorNode()

        assertEqual(Int(node.get(property: "index")), 42)

        node.set(property: "index", value: Variant(7))
        assertEqual(node.index, 7)
        // The inherited `get_index` still answers for the node's position among its siblings.
        assertEqual(node.getIndex(), -1)

        node.queueFree()
    }
}
