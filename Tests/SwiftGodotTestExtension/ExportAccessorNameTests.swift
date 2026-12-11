//
//  ExportAccessorNameTests.swift
//  SwiftGodotTestExtension
//
//  The @Godot macro registers an @Export property's accessors as `swift_get_<name>` and
//  `swift_set_<name>`. Plain `get_<name>`/`set_<name>` would take the name of an inherited
//  engine method whenever the property shares a name with an engine property (`name` on a
//  Resource, `index` on a Node). Godot 4.8 refuses such a method, and the property then binds
//  to the inherited accessors, reading and writing `resource_name` instead of the Swift storage.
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

@SwiftGodotTestSuite
final class ExportAccessorNameTests {
    public static var registeredTypes: [Object.Type] {
        return [ExportAccessorResource.self, ExportAccessorNode.self]
    }

    public func testAccessorsArePrefixed() {
        let className = StringName("ExportAccessorResource")
        assertTrue(ClassDB.classHasMethod(class: className, method: "swift_get_name", noInheritance: true))
        assertTrue(ClassDB.classHasMethod(class: className, method: "swift_set_name", noInheritance: true))
        assertFalse(ClassDB.classHasMethod(class: className, method: "get_name", noInheritance: true))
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
