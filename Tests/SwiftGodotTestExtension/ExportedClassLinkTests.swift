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
    @Export var numbers: TypedArray<Int> = []
    @Export var nodesByName: TypedDictionary<String, LinkedNode?> = [:]
    @Export var namesByNode: TypedDictionary<LinkedNode?, String> = [:]
    @Export var resourcesByNumber: TypedDictionary<Int, LinkedResource?> = [:]
    @Export var nodesByVariant: TypedDictionary<Variant?, LinkedNode?> = [:]
    @Export var untypedDictionary: TypedDictionary<Variant?, Variant?> = [:]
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
        assertExported("linked_nodes", of: "LinkingNode", hint: .typeString, hintString: hintString)
    }

    func testArrayOfResourcesRegisteredLater() {
        let hintString = "\(Variant.GType.object.rawValue)/\(PropertyHint.resourceType.rawValue):LinkedResource"
        assertExported("linked_resources", of: "LinkingNode", hint: .typeString, hintString: hintString)
    }

    func testArrayOfBuiltins() {
        assertExported("numbers", of: "LinkingNode", hint: .typeString, hintString: "\(Variant.GType.int.rawValue):")
    }

    func testDictionaries() {
        let object = Variant.GType.object.rawValue
        let string = "\(Variant.GType.string.rawValue):"
        let node = "\(object)/\(PropertyHint.nodeType.rawValue):LinkedNode"
        let resource = "\(object)/\(PropertyHint.resourceType.rawValue):LinkedResource"

        assertExported("nodes_by_name", of: "LinkingNode", hint: .typeString, hintString: "\(string);\(node)")
        assertExported("names_by_node", of: "LinkingNode", hint: .typeString, hintString: "\(node);\(string)")
        assertExported("resources_by_number", of: "LinkingNode", hint: .typeString,
                       hintString: "\(Variant.GType.int.rawValue):;\(resource)")
        assertExported("nodes_by_variant", of: "LinkingNode", hint: .typeString,
                       hintString: "\(Variant.GType.nil.rawValue):;\(node)")
        assertExported("untyped_dictionary", of: "LinkingNode", hint: .none, hintString: "")
    }

    /// GDScript finds the static type of a property from its getter, and needs the class names there.
    func testAccessorsDeclareElementTypes() {
        assertAccessors("linked_nodes", hint: .arrayType, hintString: "LinkedNode")
        assertAccessors("numbers", hint: .arrayType, hintString: "int")
        assertAccessors("nodes_by_name", hint: .dictionaryType, hintString: "String;LinkedNode")
        assertAccessors("names_by_node", hint: .dictionaryType, hintString: "LinkedNode;String")
        assertAccessors("untyped_dictionary", hint: .none, hintString: "")
    }

    /// A packed scene must store the nodes in exported containers as paths. If not, the scene has copies
    /// of the nodes, and the references are lost when the scene is opened again.
    ///
    /// This test does not make an instance of the scene: these types are registered after Godot starts,
    /// thus Godot identifies them as editor classes and does not make them from a scene.
    func testPackedSceneStoresNodesInContainersAsPaths() {
        let root = LinkingNode()
        defer { root.queueFree() }
        let child = LinkedNode()
        child.name = "Child"
        root.addChild(node: child)
        child.owner = root
        root.linkedNodes = [child, nil]
        _ = root.nodesByName.set(key: "first", value: child)
        _ = root.namesByNode.set(key: child, value: "first")

        let scene = PackedScene()
        assertEqual(scene.pack(path: root), .ok)
        guard let state = scene.getState() else {
            fail("The packed scene has no state")
            return
        }
        func stored(_ property: StringName) -> Variant? {
            for index in 0..<state.getNodePropertyCount(idx: 0)
            where state.getNodePropertyName(idx: 0, propIdx: index) == property {
                return state.getNodePropertyValue(idx: 0, propIdx: index)
            }
            return nil
        }
        func path(_ value: Variant?) -> String? {
            NodePath.fromVariant(value).map { String($0) }
        }

        let nodes = VariantArray.fromVariant(stored("linked_nodes"))
        assertEqual(nodes?.count, 2)
        assertEqual(path(nodes?[0]), "Child")
        assertNil(nodes?[1])

        let byName = VariantDictionary.fromVariant(stored("nodes_by_name"))
        assertEqual(path(byName?["first"]), "Child")

        let byNode = VariantDictionary.fromVariant(stored("names_by_node"))
        assertEqual(byNode?.size(), 1)
        assertEqual(path(byNode?.keys()[0]), "Child")
    }

    private func assertAccessors(
        _ property: String,
        hint: PropertyHint,
        hintString: String,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        func check(_ info: VariantDictionary?, _ method: String) {
            assertEqual(Int64.fromVariant(info?["hint"]), hint.rawValue, method, file: file, line: line)
            assertEqual(String.fromVariant(info?["hint_string"]), hintString, method, file: file, line: line)
        }
        var found = 0
        for method in ClassDB.classGetMethodList(class: "LinkingNode", noInheritance: true) {
            switch String.fromVariant(method["name"]) {
            case "get_\(property)":
                found += 1
                check(VariantDictionary.fromVariant(method["return"]), "getter")
            case "set_\(property)":
                found += 1
                let arguments = VariantArray.fromVariant(method["args"])
                check(VariantDictionary.fromVariant(arguments?[0]), "setter")
            default:
                continue
            }
        }
        assertEqual(found, 2, "Expected a getter and a setter for \(property)", file: file, line: line)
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
