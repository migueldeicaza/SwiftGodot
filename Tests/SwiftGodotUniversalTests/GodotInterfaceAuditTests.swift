//
//  GodotInterfaceAuditTests.swift
//  SwiftGodotUniversalTests
//

import Foundation
import Testing
@_spi(SwiftGodotRuntimePrivate) import SwiftGodotRuntime

struct GodotInterfaceAuditTests {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // SwiftGodotUniversalTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    private struct HeaderSymbolInfo {
        let name: String
        let since: String?
        let deprecated: String?
    }

    private static func parseHeaderSymbols() throws -> [String: HeaderSymbolInfo] {
        let headerURL = repoRoot
            .appendingPathComponent("Sources")
            .appendingPathComponent("GDExtension")
            .appendingPathComponent("include")
            .appendingPathComponent("gdextension_interface.h")
        let text = try String(contentsOf: headerURL, encoding: .utf8)

        let blockRegex = try NSRegularExpression(pattern: #"/\*\*(.*?)\*/"#, options: [.dotMatchesLineSeparators])
        let nameRegex = try NSRegularExpression(pattern: #"@name\s+(\S+)"#)
        let sinceRegex = try NSRegularExpression(pattern: #"@since\s+([0-9.]+)"#)
        let depRegex = try NSRegularExpression(pattern: #"@deprecated\s+([^\n]+)"#)

        let nsText = text as NSString
        var symbols: [String: HeaderSymbolInfo] = [:]

        for match in blockRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let block = nsText.substring(with: match.range(at: 1))
            let nsBlock = block as NSString
            let fullRange = NSRange(location: 0, length: nsBlock.length)
            guard let nameMatch = nameRegex.firstMatch(in: block, range: fullRange) else {
                continue
            }
            let name = nsBlock.substring(with: nameMatch.range(at: 1))
            let since = sinceRegex.firstMatch(in: block, range: fullRange).map { nsBlock.substring(with: $0.range(at: 1)) }
            let deprecated = depRegex.firstMatch(in: block, range: fullRange).map {
                nsBlock.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            symbols[name] = HeaderSymbolInfo(name: name, since: since, deprecated: deprecated)
        }
        return symbols
    }

    private static func parseEntryPointLoadedSymbols() throws -> Set<String> {
        let entryPointURL = repoRoot
            .appendingPathComponent("Sources")
            .appendingPathComponent("SwiftGodotRuntime")
            .appendingPathComponent("EntryPoint.swift")
        let text = try String(contentsOf: entryPointURL, encoding: .utf8)

        let callRegex = try NSRegularExpression(pattern: #"\b(?:load|loadOptional|lookup)\("([^"]+)"\)"#)
        let nsText = text as NSString
        var names = Set<String>()
        for match in callRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            names.insert(nsText.substring(with: match.range(at: 1)))
        }
        return names
    }

    @Test
    func entryPointSymbolsExistAndOnlyAllowlistedDeprecationsAreReferenced() throws {
        let headerSymbols = try Self.parseHeaderSymbols()
        #expect(!headerSymbols.isEmpty, "Failed to parse gdextension_interface.h")

        let loadedNames = try Self.parseEntryPointLoadedSymbols()
        #expect(loadedNames.count >= 80, "Expected at least 80 GDExtension interface lookups in EntryPoint.swift")

        // Backwards-compatibility fallbacks allowed on Godot 4.5–4.6 only (never probed on 4.7+):
        // - classdb_get_class_tag (4.5–4.6 only; 4.7+ uses ClassDB.classExists)
        // - classdb_register_extension_class5 (4.5–4.6; 4.7+ uses ...class6)
        // - classdb_construct_object2 (4.5–4.6; 4.7+ uses ...construct_object3)
        //
        // Also allowed on 4.7+, and optional:
        // - classdb_construct_object (the only one that makes the signal mutex)
        let allowedDeprecated: Set<String> = [
            "classdb_get_class_tag",
            "classdb_register_extension_class5",
            "classdb_construct_object2",
            "classdb_construct_object",
        ]

        var unknown: [String] = []
        var unexpectedDeprecated: [String] = []
        for name in loadedNames.sorted() {
            guard let info = headerSymbols[name] else {
                unknown.append(name)
                continue
            }
            if info.deprecated != nil && !allowedDeprecated.contains(name) {
                unexpectedDeprecated.append("\(name) (\(info.deprecated!))")
            }
        }

        #expect(unknown.isEmpty, "Unknown GDExtension interface functions in EntryPoint.swift: \(unknown)")
        #expect(unexpectedDeprecated.isEmpty, "Unexpected deprecated GDExtension functions in EntryPoint.swift: \(unexpectedDeprecated)")
    }

    @Test
    func resolveOnGodot47StandardProbesOnlyTheDeprecatedConstructFunction() throws {
        let headerSymbols = try Self.parseHeaderSymbols()
        let deprecatedNames = Set(headerSymbols.values.filter { $0.deprecated != nil }.map(\.name))

        let dummy = UnsafeRawPointer(bitPattern: 0x1000)!
        var queried: [String] = []

        let iface = try resolveGodotInterface(
            lookup: { name in
                queried.append(name)
                return dummy
            },
            readVersion2: { _ in
                GodotVersion(major: 4, minor: 7, patch: 0, status: "stable", build: "official", fullName: "Godot Engine v4.7.stable.official")
            }
        )

        #expect(iface.godotVersion == .v4_7)
        #expect(iface.godotVersion.status == "stable")
        #expect(iface.classdb_get_class_tag == nil)
        if case .v6 = iface.classdb_register_extension_class {
            // expected
        } else {
            Issue.record("Expected classdb_register_extension_class6 (.v6) on Godot 4.7")
        }
        if case .v3 = iface.classdb_construct_object {
            // expected
        } else {
            Issue.record("Expected classdb_construct_object3 (.v3) on Godot 4.7")
        }

        #expect(iface.classdb_construct_object_postinitialized != nil)

        // `classdb_construct_object3` does not make the signal mutex, so the deprecated function is still necessary.
        let probedDeprecated = queried.filter { deprecatedNames.contains($0) }
        #expect(probedDeprecated == ["classdb_construct_object"], "Godot 4.7+ must not probe other deprecated symbols, probed: \(probedDeprecated)")
    }

    @Test
    func resolveOnGodot47DeprecatedNoSucceedsWithZeroDeprecatedSymbols() throws {
        let headerSymbols = try Self.parseHeaderSymbols()
        let deprecatedNames = Set(headerSymbols.values.filter { $0.deprecated != nil }.map(\.name))

        let dummy = UnsafeRawPointer(bitPattern: 0x1000)!
        let iface = try resolveGodotInterface(
            lookup: { name in
                deprecatedNames.contains(name) ? nil : dummy
            },
            readVersion2: { _ in GodotVersion(major: 4, minor: 7, patch: 0) }
        )

        #expect(iface.godotVersion == .v4_7)
        #expect(iface.classdb_get_class_tag == nil)
        if case .v6 = iface.classdb_register_extension_class {
            // expected
        } else {
            Issue.record("Expected .v6 registration on Godot 4.7 deprecated=no")
        }
        if case .v3 = iface.classdb_construct_object {
            // expected
        } else {
            Issue.record("Expected .v3 construction on Godot 4.7 deprecated=no")
        }
        #expect(iface.classdb_construct_object_postinitialized == nil)
    }

    @Test
    func resolveOnGodot46UsesV5V2AndRequiresClassTag() throws {
        let dummy = UnsafeRawPointer(bitPattern: 0x1000)!
        let missingIn46: Set<String> = [
            "classdb_register_extension_class6",
            "classdb_construct_object3",
        ]
        var queried: [String] = []

        let iface = try resolveGodotInterface(
            lookup: { name in
                queried.append(name)
                return missingIn46.contains(name) ? nil : dummy
            },
            readVersion2: { _ in GodotVersion(major: 4, minor: 6, patch: 0) }
        )

        #expect(iface.godotVersion == .v4_6)
        #expect(iface.classdb_get_class_tag != nil)
        if case .v5 = iface.classdb_register_extension_class {
            // expected
        } else {
            Issue.record("Expected .v5 registration on Godot 4.6")
        }
        if case .v2 = iface.classdb_construct_object {
            // expected
        } else {
            Issue.record("Expected .v2 construction on Godot 4.6")
        }
        #expect(queried.contains("classdb_get_class_tag"))
        #expect(!queried.contains("get_godot_version"))
        #expect(!queried.contains("classdb_register_extension_class6"))
        #expect(!queried.contains("classdb_register_extension_class4"))
        #expect(!queried.contains("classdb_construct_object3"))

        #expect(throws: GodotInterfaceLoadError.missingFunction("classdb_get_class_tag")) {
            _ = try resolveGodotInterface(
                lookup: { name in
                    if missingIn46.contains(name) || name == "classdb_get_class_tag" {
                        return nil
                    }
                    return dummy
                },
                readVersion2: { _ in GodotVersion(major: 4, minor: 6, patch: 0) }
            )
        }
    }

    @Test
    func resolveRejectsGodot44() {
        // These are the interfaces that Godot 4.4 does not have.
        let dummy = UnsafeRawPointer(bitPattern: 0x1000)!
        let missingIn44: Set<String> = [
            "get_godot_version2",
            "register_main_loop_callbacks",
            "classdb_register_extension_class6",
            "classdb_register_extension_class5",
            "classdb_construct_object3",
        ]
        #expect(throws: GodotInterfaceLoadError.missingVersionFunction) {
            _ = try resolveGodotInterface(
                lookup: { missingIn44.contains($0) ? nil : dummy },
                readVersion2: { _ in GodotVersion(major: 4, minor: 4, patch: 0) }
            )
        }
    }

    @Test
    func resolveFailsWhenRequiredInterfacesAreMissing() {
        let dummy = UnsafeRawPointer(bitPattern: 0x1000)!

        #expect(throws: GodotInterfaceLoadError.missingVersionFunction) {
            _ = try resolveGodotInterface(
                lookup: { name in
                    name == "get_godot_version2" ? nil : dummy
                },
                readVersion2: { _ in GodotVersion(major: 4, minor: 7, patch: 0) }
            )
        }

        #expect(throws: GodotInterfaceLoadError.missingClassRegistrationFunction) {
            _ = try resolveGodotInterface(
                lookup: { name in
                    if name == "classdb_register_extension_class6"
                        || name == "classdb_register_extension_class5" {
                        return nil
                    }
                    return dummy
                },
                readVersion2: { _ in GodotVersion(major: 4, minor: 7, patch: 0) }
            )
        }

        #expect(throws: GodotInterfaceLoadError.missingObjectConstructionFunction) {
            _ = try resolveGodotInterface(
                lookup: { name in
                    if name == "classdb_construct_object3" || name == "classdb_construct_object2" {
                        return nil
                    }
                    return dummy
                },
                readVersion2: { _ in GodotVersion(major: 4, minor: 7, patch: 0) }
            )
        }
    }

    @Test
    func godotVersionEqualityHashingAndOrderingAgree() {
        let a = GodotVersion(major: 4, minor: 7, patch: 0, status: "stable", build: "official", fullName: "Godot v4.7.0")
        let b = GodotVersion(major: 4, minor: 7, patch: 0, status: "beta1", build: "custom", fullName: "Godot v4.7-beta1")
        let c = GodotVersion.v4_7

        #expect(a == b)
        #expect(a == c)
        #expect(b == c)
        #expect(a.hashValue == b.hashValue)
        #expect(a.hashValue == c.hashValue)
        #expect(!(a < b))
        #expect(!(b < a))

        let ordered = [
            GodotVersion.v4_5,
            GodotVersion.v4_6,
            GodotVersion.v4_7,
            GodotVersion(major: 4, minor: 7, patch: 1),
            GodotVersion(major: 4, minor: 8, patch: 0),
            GodotVersion(major: 5, minor: 0, patch: 0),
        ]
        for i in 0..<(ordered.count - 1) {
            #expect(ordered[i] < ordered[i + 1])
            #expect(ordered[i] != ordered[i + 1])
            #expect(!(ordered[i + 1] < ordered[i]))
        }

        #expect(GodotVersion.v4_7.description == "4.7.0")
        #expect(a.description == "Godot v4.7.0")
    }
}
