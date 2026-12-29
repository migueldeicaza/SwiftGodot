//
//  ExportedClassLinkTests.swift
//  SwiftGodotTestExtension
//
//  Tests that an exported link to another class works no matter which class is registered first
//

import SwiftGodot

@Godot
class LinkingNode: Node {
    @Export var linkedNode: LinkedNode?
    @Export var linkedNodes: TypedArray<LinkedNode?> = []
    @Export var linkedResources: TypedArray<LinkedResource?> = []
}

@Godot
class LinkedNode: Node {
    @Export var linkingNode: LinkingNode?
}

@Godot
class LinkedResource: Resource {
}

@SwiftGodotTestSuite
final class ExportedClassLinkTests {
    // The order matters here, LinkingNode has to be registered before the classes it links to
    public static var registeredTypes: [Object.Type] {
        [LinkingNode.self, LinkedNode.self, LinkedResource.self]
    }

    func testLinkToNodeRegisteredLater() {
        assertExported("linked_node", of: "LinkingNode", hint: .nodeType, hintString: "LinkedNode")
    }

    func testLinkToNodeRegisteredEarlier() {
        assertExported("linking_node", of: "LinkedNode", hint: .nodeType, hintString: "LinkingNode")
    }

    func testArrayOfNodesRegisteredLater() {
        let hintString = "\(Variant.GType.object.rawValue)/\(PropertyHint.nodeType.rawValue):LinkedNode"
        assertExported("linked_nodes", of: "LinkingNode", hint: .arrayType, hintString: hintString)
    }

    func testArrayOfResourcesRegisteredLater() {
        let hintString = "\(Variant.GType.object.rawValue)/\(PropertyHint.resourceType.rawValue):LinkedResource"
        assertExported("linked_resources", of: "LinkingNode", hint: .arrayType, hintString: hintString)
    }

    private func assertExported(
        _ property: String,
        of className: StringName,
        hint: PropertyHint,
        hintString: String,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        for prop in ClassDB.classGetPropertyList(class: className, noInheritance: true) {
            guard let nameV = prop["name"], String(nameV) == property else { continue }
            guard let hintV = prop["hint"], let hintStringV = prop["hint_string"] else { continue }

            assertEqual(Int64(hintV), hint.rawValue, file: file, line: line)
            assertEqual(String(hintStringV), hintString, file: file, line: line)
            return
        }
        fail("Expected to find an exported '\(property)' property on \(className)", file: file, line: line)
    }
}
