//
//  NilVariantTests.swift
//  SwiftGodotTestExtension
//
//  Only the type tag (the first 32 bits) identifies a Nil Variant. The padding after the tag is not initialized,
//  and a Variant that becomes Nil can keep its old payload.
//  These tests build such a Nil on purpose, because one received from Godot only has leftover bytes some of the time.
//

import SwiftGodot

@SwiftGodotTestSuite
final class NilVariantTests {
    /// The three words of a Nil Variant, with leftovers everywhere but in the type tag.
    private let nilWithLeftovers: [UInt64] = [0xDEAD_BEEF_0000_0000, 0x1234_5678_9ABC_DEF0, 0x0FED_CBA9_8765_4321]

    /// Calls `body` with the raw arguments of a call whose only argument is the Variant made of `words`.
    private func withRawArguments(_ words: [UInt64], _ body: (RawArguments) -> Void) {
        words.withUnsafeBytes { content in
            let pointers: [UnsafeRawPointer?] = [content.baseAddress]
            pointers.withUnsafeBufferPointer { body(RawArguments(args: $0.baseAddress!)) }
        }
    }

    public func testCopyingNilWithLeftoverBytes() {
        nilWithLeftovers.withUnsafeBytes { bytes in
            let content = bytes.load(as: VariantContent.self)
            assertNil(Variant(copying: content), "a Nil is nil whatever its unused bytes hold")
        }
    }

    public func testOptionalArgumentIsNilWithLeftoverBytes() {
        withRawArguments(nilWithLeftovers) { arguments in
            do {
                let value: Variant? = try arguments.fetchArgument(at: 0)
                assertNil(value, "a Nil argument is nil whatever its unused bytes hold")
            } catch {
                fail("\(error)")
            }
        }
    }

    public func testRequiredArgumentThrowsForNilWithLeftoverBytes() {
        withRawArguments(nilWithLeftovers) { arguments in
            do {
                let value: Variant = try arguments.fetchArgument(at: 0)
                fail("Expected an error, got a Variant of type \(value.gtype)")
            } catch {
                // Expected: the argument is Nil
            }
        }
    }

    /// Zero, false and the empty string are not Nil.
    public func testZeroValuesAreNotNil() {
        assertEqual(Variant(copying: Variant(0).content).flatMap { Int($0) }, 0)
        assertEqual(Variant(copying: Variant(false).content).flatMap { Bool($0) }, false)

        // The empty string has a heap buffer, so the source must stay alive during the copy
        let empty = Variant("")
        withExtendedLifetime(empty) {
            assertEqual(Variant(copying: empty.content).flatMap { String($0) }, "")
        }
    }
}
