//
//  GDExtension47MigrationTests.swift
//  SwiftGodotTestExtension
//

import Foundation
import GDExtension
import SwiftGodot
@_spi(SwiftGodotRuntimePrivate) import SwiftGodotRuntime
#if DEBUG
@testable import SwiftGodotRuntime
#endif

// MARK: - Virtual method hash dispatch fixture

@Godot
final class GlyphOverrideTextServer: TextServerExtension {
    var drawCallCount = 0
    var lastOversampling: Double = -1
    var lastGlyphIndex: Int = -1

    override func _fontDrawGlyph(
        fontRid: RID,
        canvas: RID,
        size: Int,
        pos: Vector2,
        index: Int,
        color: Color,
        oversampling: Double
    ) {
        drawCallCount += 1
        lastGlyphIndex = index
        lastOversampling = oversampling
    }
}

// MARK: - NOTIFICATION_POSTINITIALIZE & RefCounted ownership fixtures

@Godot
final class PostInitProbeNode: Node {
    var storedValue: Int = 77
    var postInitCount: Int = 0
    var sawInitializedValue: Bool = false

    required init(_ context: InitContext) {
        super.init(context)
    }

    init(customValue: Int) {
        self.storedValue = customValue
        guard let context = InitContext.createObject(className: Self.godotClassName) else {
            fatalError("Failed to create PostInitProbeNode")
        }
        super.init(context)
    }

    override func _notification(code: Int, reversed: Bool) {
        if code == Object.notificationPostinitialize {
            postInitCount += 1
            sawInitializedValue = (storedValue == 77 || storedValue == 123)
        }
    }
}

@Godot
final class OwnershipTestResource: Resource {
    var tag: Int = 11
    var postInitCount: Int = 0
    var initTempRefCounts: [Int32] = []

    required init(_ context: InitContext) {
        super.init(context)
        recordTemporaryVariantCycle()
    }

    init(customTag: Int) {
        self.tag = customTag
        guard let context = InitContext.createObject(className: Self.godotClassName) else {
            fatalError("Failed to create OwnershipTestResource")
        }
        super.init(context)
        recordTemporaryVariantCycle()
    }

    private func recordTemporaryVariantCycle() {
        let before = getReferenceCount()
        var during: Int32 = -1
        do {
            let temp = Variant(self)
            during = getReferenceCount()
            _ = temp
        }
        let after = getReferenceCount()
        initTempRefCounts = [before, during, after]
    }

    override func _notification(code: Int, reversed: Bool) {
        if code == Object.notificationPostinitialize {
            postInitCount += 1
        }
    }
}

@Godot
final class PostInitRefTest: Resource {
    static var lastNotifiedObjectId: ObjectIdentifier? = nil

    var postInitTag: Int = 0
    var postInitCount: Int = 0
    var notificationTempRefCounts: [Int32] = []

    override func _notification(code: Int, reversed: Bool) {
        if code == Object.notificationPostinitialize {
            postInitCount += 1
            let before = getReferenceCount()
            var during: Int32 = -1
            do {
                let temp = Variant(self)
                during = getReferenceCount()
                _ = temp
            }
            let after = getReferenceCount()
            notificationTempRefCounts = [before, during, after]
            postInitTag = 4242
            Self.lastNotifiedObjectId = ObjectIdentifier(self)
        }
    }
}

@Godot
final class DynamicPropertyListNode: Node {
    var dynamicNames: [String] = ["Alpha"]

    override func _getPropertyList() -> [PropInfo]? {
        dynamicNames.map { name in
            PropInfo(
                propertyType: .int,
                propertyName: StringName(name),
                className: "DynamicPropertyListNode",
                hint: .none,
                hintStr: "",
                usage: .default
            )
        }
    }
}

@Godot
final class ReboundScriptResource: Resource {
    var marker: Int = 9001
}

/// `TileMapLayer` connects its `renamed` signal in `NOTIFICATION_POSTINITIALIZE`.
@Godot
final class NativeSetupProbeLayer: TileMapLayer {
    var connectionsInInit: Int = -1

    required init(_ context: InitContext) {
        super.init(context)
        connectionsInInit = Int(getSignalConnectionList(signal: "renamed").size())
    }
}

/// `Label` fills the theme cache that its minimum size uses in `NOTIFICATION_POSTINITIALIZE`.
@Godot
final class ThemeInInitLabel: Label {
    var heightInInit: Float = -1

    required init(_ context: InitContext) {
        super.init(context)
        heightInInit = getMinimumSize().y
    }
}

@Godot
final class SpatialComponentOverride: OpenXRSpatialComponentData {
    override func _getStructureData(next: UInt) -> UInt { next }
}

/// Finds whether an object has a signal mutex. Godot calls `equal_func` of a custom callable while it holds that
/// mutex, so another thread that uses the object's signals must wait until the comparison returns.
private enum SignalMutexProbe {
    nonisolated(unsafe) static var isArmed = false
    nonisolated(unsafe) static var otherThreadWaited = false
    static let comparing = DispatchSemaphore(value: 0)
    static let otherThreadDone = DispatchSemaphore(value: 0)

    /// All the callables have the same hash, so Godot must compare them.
    static func makeCallable(id: Int) -> Callable {
        var info = GDExtensionCallableCustomInfo2()
        info.callable_userdata = UnsafeMutableRawPointer(bitPattern: id)
        info.token = extensionInterface.getLibrary()
        info.call_func = { _, _, _, _, error in error?.pointee.error = GDEXTENSION_CALL_OK }
        info.hash_func = { _ in 0x5157_4654 }
        info.equal_func = { a, b in
            if SignalMutexProbe.isArmed {
                SignalMutexProbe.isArmed = false
                SignalMutexProbe.comparing.signal()
                SignalMutexProbe.otherThreadWaited =
                    SignalMutexProbe.otherThreadDone.wait(timeout: .now() + 0.25) == .timedOut
            }
            return a == b ? 1 : 0
        }
        var content = Callable.zero
        gi.callable_custom_create2(&content, &info)
        return Callable(takingOver: content)
    }

    static func hasSignalMutex(_ resource: Resource) -> Bool {
        let connected = makeCallable(id: 1)
        let other = makeCallable(id: 2)
        _ = resource.connect(signal: "changed", callable: connected)
        defer { resource.disconnect(signal: "changed", callable: connected) }

        otherThreadWaited = false
        isArmed = true
        let finished = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let shared = resource
        DispatchQueue.global().async {
            comparing.wait()
            _ = shared.hasConnections(signal: "changed")
            otherThreadDone.signal()
            finished.signal()
        }
        _ = resource.isConnected(signal: "changed", callable: other)
        finished.wait()
        // Leave the semaphore at 0 for the next call.
        if otherThreadWaited {
            otherThreadDone.wait()
        }
        return otherThreadWaited
    }
}

/// Not registered with Godot, so Godot reports its objects as plain `RefCounted`.
final class UnregisteredRefCounted: RefCounted {}

// MARK: - Test Suite

@SwiftGodotTestSuite
final class GDExtension47MigrationTests {
    public static var registeredTypes: [Object.Type] {
        [
            GlyphOverrideTextServer.self,
            DynamicPropertyListNode.self,
            ReboundScriptResource.self,
            ThemeInInitLabel.self,
        ]
    }

    // MARK: Virtual method hash dispatch

    public func testVirtualMethodHashRejectsLegacySignatureAndDispatches47Signature() {
        let oldSixArgHash: UInt32 = 309868464
        let newSevenArgHash: UInt32 = 404525066

        assertNil(
            GlyphOverrideTextServer.getVirtualDispatcher(name: "_font_draw_glyph", hash: oldSixArgHash),
            "Old 6-argument compatibility hash must be rejected"
        )
        assertNotNil(
            GlyphOverrideTextServer.getVirtualDispatcher(name: "_font_draw_glyph", hash: newSevenArgHash),
            "Current 7-argument hash must return the Swift virtual proxy"
        )

        if godotVersion >= .v4_7 {
            let server = GlyphOverrideTextServer()
            server.fontDrawGlyph(
                fontRid: RID(),
                canvas: RID(),
                size: 16,
                pos: Vector2(x: 1, y: 2),
                index: 42,
                color: Color(r: 1, g: 1, b: 1, a: 1),
                oversampling: 1.5
            )
            assertEqual(server.drawCallCount, 1, "_fontDrawGlyph override must be invoked exactly once")
            assertEqual(server.lastGlyphIndex, 42, "Glyph index must arrive intact")
            assertApproxEqual(server.lastOversampling, 1.5, "7th argument oversampling must arrive intact")
        }
    }

    /// Godot 4.7 only removed `const` from this method, so the proxy can also serve the hash of Godot 4.6.
    public func testVirtualMethodHashAcceptsLayoutCompatibleSignature() {
        for hash: UInt32 in [923996154, 3744713108] {
            assertNotNil(
                SpatialComponentOverride.getVirtualDispatcher(name: "_get_structure_data", hash: hash),
                "Hash \(hash) must return the Swift virtual proxy"
            )
        }
        assertNil(SpatialComponentOverride.getVirtualDispatcher(name: "_get_structure_data", hash: 1))
    }

    // MARK: NOTIFICATION_POSTINITIALIZE

    public func testPostinitializeDeliveredOnceForSwiftCustomAndClassDBConstruction() {
        let swiftNode = PostInitProbeNode()
        defer { swiftNode.queueFree() }
        assertEqual(swiftNode.postInitCount, 1, "Swift init() must deliver NOTIFICATION_POSTINITIALIZE once")
        assertTrue(swiftNode.sawInitializedValue, "Swift stored properties must be initialized before NOTIFICATION_POSTINITIALIZE")

        let customNode = PostInitProbeNode(customValue: 123)
        defer { customNode.queueFree() }
        assertEqual(customNode.postInitCount, 1, "InitContext.createObject must deliver NOTIFICATION_POSTINITIALIZE once")
        assertEqual(customNode.storedValue, 123)
        assertTrue(customNode.sawInitializedValue)

        guard let variant = ClassDB.instantiate(class: "PostInitProbeNode"),
              let instantiated = variant.asObject(PostInitProbeNode.self) else {
            fail("ClassDB.instantiate(\"PostInitProbeNode\") failed")
            return
        }
        defer { instantiated.queueFree() }
        assertEqual(instantiated.postInitCount, 1, "ClassDB.instantiate must deliver NOTIFICATION_POSTINITIALIZE once")
        assertTrue(instantiated.sawInitializedValue)
    }

    /// The initializer of a Swift subclass can use state that the native class makes in NOTIFICATION_POSTINITIALIZE.
    public func testNativeSetupIsCompleteInSwiftInitializer() {
        let layer = NativeSetupProbeLayer()
        defer { layer.queueFree() }
        assertEqual(layer.connectionsInInit, 1, "init() must run after the native setup")

        guard let created = ClassDB.instantiate(class: "NativeSetupProbeLayer")?.asObject(NativeSetupProbeLayer.self) else {
            fail("ClassDB.instantiate(\"NativeSetupProbeLayer\") failed")
            return
        }
        defer { created.queueFree() }
        assertEqual(created.connectionsInInit, 1, "ClassDB.instantiate must run the Swift initializer after the native setup")
        assertEqual(created.getSignalConnectionList(signal: "renamed").size(), 1, "The native setup must run once")

        // Without the native setup, Label uses a null font here and the process stops.
        guard layer.connectionsInInit == 1, created.connectionsInInit == 1 else { return }
        let label = ThemeInInitLabel()
        defer { label.queueFree() }
        assertTrue(label.heightInInit > 0, "Label must have its theme font in the Swift initializer")
    }

    /// Another extension constructs our class without the notification, then sends it. The native classes must get it once.
    public func testCallerThatSendsPostinitializeDoesNotRepeatNativeSetup() {
        let name = StringName("NativeSetupProbeLayer")
        let handle: GodotNativeObjectPointer?
        switch gi.classdb_construct_object {
        case .v3(let construct): handle = construct(&name.content)
        case .v2(let construct): handle = construct(&name.content)
        }
        guard let handle,
              let layer: NativeSetupProbeLayer = getOrInitSwiftObject(nativeHandle: handle, ownership: .borrowed) else {
            fail("Failed to construct NativeSetupProbeLayer")
            return
        }
        defer { layer.queueFree() }
        assertEqual(layer.getSignalConnectionList(signal: "renamed").size(), 0, "The caller sends the notification")
        layer.notification(what: Int32(Object.notificationPostinitialize))
        assertEqual(layer.getSignalConnectionList(signal: "renamed").size(), 1)
    }

    /// Objects that are not nodes use a mutex to protect their signals from other threads.
    public func testConstructedObjectsHaveSignalMutex() {
        // Godot built with `deprecated=no` has no function that makes the mutex.
        guard gi.classdb_construct_object_postinitialized != nil else { return }

        assertTrue(SignalMutexProbe.hasSignalMutex(Resource()), "A framework object must have a signal mutex")
        assertTrue(SignalMutexProbe.hasSignalMutex(OwnershipTestResource()), "A Swift subclass must have a signal mutex")
        guard let created = ClassDB.instantiate(class: "OwnershipTestResource")?.asObject(OwnershipTestResource.self) else {
            fail("ClassDB.instantiate(\"OwnershipTestResource\") failed")
            return
        }
        assertTrue(SignalMutexProbe.hasSignalMutex(created), "An object that Godot creates must have a signal mutex")
    }

    // MARK: createFunc2 / createFunc3 Variant(self) inside _notification survival test

    public func testTemporaryVariantInPostinitializePreservesSwiftInstanceAndFreesCleanly() {
        PostInitRefTest.lastNotifiedObjectId = nil
        var nativeInstanceId: Int64 = 0

        do {
            var variant: Variant? = ClassDB.instantiate(class: "PostInitRefTest")
            guard variant != nil else {
                fail("ClassDB.instantiate(\"PostInitRefTest\") returned nil")
                return
            }

            // Flush any queued releases before unwrapping: if `createFunc2` had strongified
            // before sending POSTINITIALIZE, the temporary Variant(self) inside `_notification`
            // would have weakened the wrapper, losing the Swift instance here.
            releasePendingObjects()

            guard let expectedId = PostInitRefTest.lastNotifiedObjectId else {
                fail("PostInitRefTest did not receive NOTIFICATION_POSTINITIALIZE")
                return
            }

            guard let unwrapped = variant?.asObject(PostInitRefTest.self) else {
                fail("Expected PostInitRefTest wrapper from Variant")
                return
            }
            nativeInstanceId = Int64(bitPattern: UInt64(unwrapped.getInstanceId()))

            assertEqual(ObjectIdentifier(unwrapped), expectedId, "Must preserve the exact Swift instance notified during construction")
            assertEqual(unwrapped.postInitTag, 4242, "Stored Swift state written in _notification must survive")
            assertEqual(unwrapped.postInitCount, 1, "NOTIFICATION_POSTINITIALIZE must run exactly once")
            assertEqual(unwrapped.notificationTempRefCounts, [1, 2, 1], "Temporary Variant(self) in _notification must transition 1 -> 2 -> 1")
            assertEqual(unwrapped.getReferenceCount(), 2, "Variant + Swift wrapper must hold 2 references")

            variant = nil
            assertEqual(unwrapped.getReferenceCount(), 1, "Dropping Variant must leave 1 reference held by Swift wrapper")
        }

        releasePendingObjects()
        assertFalse(
            GD.isInstanceIdValid(id: nativeInstanceId),
            "Native PostInitRefTest must be destroyed once both Variant and Swift wrapper are released"
        )
    }

    // MARK: RefCounted ownership & leak checks (both single-process and with_multi_process)

    public func testSwiftConstructedRefCountedOwnershipAndNoLeak() {
        var swiftId: Int64 = 0
        do {
            let res = OwnershipTestResource()
            swiftId = Int64(bitPattern: UInt64(res.getInstanceId()))
            assertEqual(res.initTempRefCounts, [1, 2, 1], "Temporary Variant(self) in init must transition 1 -> 2 -> 1")
            assertEqual(res.postInitCount, 1, "Swift RefCounted init() must receive NOTIFICATION_POSTINITIALIZE once")
            assertEqual(res.getReferenceCount(), 1, "Swift RefCounted must have reference count 1")
        }
        releasePendingObjects()
        assertFalse(
            GD.isInstanceIdValid(id: swiftId),
            "Swift-constructed RefCounted leaked after dropping its last Swift reference"
        )

        var customId: Int64 = 0
        do {
            let res = OwnershipTestResource(customTag: 99)
            customId = Int64(bitPattern: UInt64(res.getInstanceId()))
            assertEqual(res.tag, 99)
            assertEqual(res.initTempRefCounts, [1, 2, 1], "Temporary Variant(self) in custom InitContext.createObject init must transition 1 -> 2 -> 1")
            assertEqual(res.postInitCount, 1, "InitContext.createObject on RefCounted must receive NOTIFICATION_POSTINITIALIZE once")
            assertEqual(res.getReferenceCount(), 1, "Custom-constructed RefCounted must have reference count 1")
        }
        releasePendingObjects()
        assertFalse(
            GD.isInstanceIdValid(id: customId),
            "InitContext.createObject RefCounted leaked after dropping its last Swift reference"
        )
    }

    public func testClassDBInstantiatedRefCountedOwnershipAndNoLeak() {
        var instanceId: Int64 = 0
        do {
            var variant: Variant? = ClassDB.instantiate(class: "OwnershipTestResource")
            guard let unwrapped = variant?.asObject(OwnershipTestResource.self) else {
                fail("ClassDB.instantiate(\"OwnershipTestResource\") did not unwrap")
                return
            }
            instanceId = Int64(bitPattern: UInt64(unwrapped.getInstanceId()))
            assertEqual(unwrapped.initTempRefCounts, [1, 2, 1])
            assertEqual(unwrapped.postInitCount, 1)
            assertEqual(unwrapped.getReferenceCount(), 2, "Returned Variant and Swift wrapper must hold 2 references")

            variant = nil
            assertEqual(unwrapped.getReferenceCount(), 1, "Dropping Variant must leave 1 reference for the Swift wrapper")
        }
        releasePendingObjects()
        assertFalse(
            GD.isInstanceIdValid(id: instanceId),
            "ClassDB-instantiated RefCounted must be destroyed after both Variant and wrapper are released"
        )
    }

    /// Wraps an object again after its wrapper died, but before the deferred release runs. The new wrapper must
    /// survive that release with a reference of its own, and must not leak.
    public func testRewrappingBeforeDeferredReleaseBalancesReferences() {
        func check(_ label: String, make: () -> RefCounted) {
            var id: Int64 = 0
            var nativeHandle: GodotNativeObjectPointer? = nil
            do {
                let first = make()
                id = Int64(bitPattern: UInt64(first.getInstanceId()))
                nativeHandle = first.handle
            }
            guard let nativeHandle, GD.isInstanceIdValid(id: id) else {
                fail("\(label): the object must be alive until its deferred release")
                return
            }
            do {
                guard let again: RefCounted = getOrInitSwiftObject(nativeHandle: nativeHandle, ownership: .borrowed) else {
                    fail("\(label): the object must be wrapped again before its deferred release")
                    return
                }
                releasePendingObjects()
                assertTrue(again.isValid, "\(label): the new wrapper must survive the release of the old one")
                assertEqual(again.getReferenceCount(), 1, "\(label): only the new wrapper must hold a reference")
                assertTrue(
                    GD.instanceFromId(instanceId: id) === again,
                    "\(label): a later lookup must return the new wrapper"
                )
            }
            releasePendingObjects()
            assertFalse(GD.isInstanceIdValid(id: id), "\(label): the object leaked")
        }

        check("framework type") { RefCounted() }
        check("user type") { OwnershipTestResource() }
    }

    /// The recorded binding of an unregistered subclass is in the table of user types, but its new wrapper is a plain
    /// framework type. The new wrapper must use the recorded binding, or Godot's callbacks go to the old one.
    public func testRewrappingUnregisteredSubclassReusesBinding() {
        var id: Int64 = 0
        var nativeHandle: GodotNativeObjectPointer? = nil
        do {
            let first = UnregisteredRefCounted()
            id = Int64(bitPattern: UInt64(first.getInstanceId()))
            nativeHandle = first.handle
        }
        guard let nativeHandle, GD.isInstanceIdValid(id: id) else {
            fail("The object must be alive until its deferred release")
            return
        }
        do {
            guard let again: RefCounted = getOrInitSwiftObject(nativeHandle: nativeHandle, ownership: .borrowed),
                  let later: RefCounted = getOrInitSwiftObject(nativeHandle: nativeHandle, ownership: .borrowed) else {
                fail("The object must be wrapped again before its deferred release")
                return
            }
            assertTrue(later === again, "A later lookup must return the same wrapper")
            releasePendingObjects()
            assertEqual(again.getReferenceCount(), 1, "Only the new wrapper must hold a reference")
        }
        releasePendingObjects()
        assertFalse(GD.isInstanceIdValid(id: id), "The object leaked")
    }

    /// Godot releases the instance data of a user type once, so a rebind must not retain its reference again.
    public func testRewrappingUserTypeDoesNotLeakWrappedReference() {
        #if DEBUG
        weak var reference: WrappedReference? = nil
        do {
            var id: Int64 = 0
            do {
                let first = OwnershipTestResource()
                id = Int64(bitPattern: UInt64(first.getInstanceId()))
                reference = first.wrapper
            }
            do {
                let again = GD.instanceFromId(instanceId: id) as? OwnershipTestResource
                assertNotNil(again, "The object must be wrapped again before its deferred release")
                assertTrue(again?.wrapper === reference, "The new wrapper must reuse the recorded reference")
                releasePendingObjects()
            }
            releasePendingObjects()
            assertFalse(GD.isInstanceIdValid(id: id), "The object leaked")
        }
        assertNil(reference, "The WrappedReference leaked")
        #endif
    }

    /// Gets a wrapper for the same object from 8 threads at the same time.
    private func wrapConcurrently(_ nativeHandle: GodotNativeObjectPointer) -> [RefCounted?] {
        let threads = 8
        var wrappers = [RefCounted?](repeating: nil, count: threads)
        wrappers.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let buffer = buffer
            nonisolated(unsafe) let nativeHandle = nativeHandle
            DispatchQueue.concurrentPerform(iterations: threads) { index in
                buffer[index] = getOrInitSwiftObject(nativeHandle: nativeHandle, ownership: .borrowed)
            }
        }
        return wrappers
    }

    /// Threads that wrap an object for the first time must all get one wrapper.
    public func testConcurrentFirstWrapsShareOneWrapper() {
        for _ in 0..<200 {
            var variant: Variant? = ClassDB.instantiate(class: "Resource")
            var rawHandle: GodotNativeObjectPointer? = nil
            if let v = variant {
                Object.selfFromVariant(&rawHandle, &v.content)
            }
            guard let rawHandle else {
                fail("Failed to extract the native handle from the Variant")
                return
            }
            let id = Int64(bitPattern: UInt64(gi.object_get_instance_id(rawHandle)))
            do {
                let wrappers = wrapConcurrently(rawHandle)
                guard let winner = wrappers[0], wrappers.allSatisfy({ $0 === winner }) else {
                    fail("The threads got different wrappers")
                    return
                }
                assertEqual(winner.getReferenceCount(), 2, "The Variant and the shared wrapper must hold one reference each")
                variant = nil
                assertEqual(winner.getReferenceCount(), 1, "Only the shared wrapper must hold a reference")
            }
            releasePendingObjects()
            assertFalse(GD.isInstanceIdValid(id: id), "The object leaked")
        }
    }

    /// Threads that find the same dead wrapper must all get one new wrapper.
    public func testConcurrentRewrapsShareOneWrapper() {
        func check(_ label: String, make: () -> RefCounted) {
            for _ in 0..<200 {
                var id: Int64 = 0
                var nativeHandle: GodotNativeObjectPointer? = nil
                do {
                    let first = make()
                    id = Int64(bitPattern: UInt64(first.getInstanceId()))
                    nativeHandle = first.handle
                }
                guard let nativeHandle else {
                    fail("\(label): the object must have a handle")
                    return
                }
                do {
                    let wrappers = wrapConcurrently(nativeHandle)
                    guard let winner = wrappers[0], wrappers.allSatisfy({ $0 === winner }) else {
                        fail("\(label): the threads got different wrappers")
                        return
                    }
                    releasePendingObjects()
                    assertEqual(winner.getReferenceCount(), 1, "\(label): only the shared wrapper must hold a reference")
                }
                releasePendingObjects()
                assertFalse(GD.isInstanceIdValid(id: id), "\(label): the object leaked")
            }
        }

        check("framework type") { RefCounted() }
        check("user type") { OwnershipTestResource() }
    }

    /// An object whose count is already 0 is about to be destroyed, so it must not get a new wrapper.
    public func testRewrappingUnreferencedObjectReturnsNil() {
        guard swiftGodotRuntimeIsMultiProcess else { return }

        var nativeHandle: GodotNativeObjectPointer? = nil
        do {
            let first = RefCounted()
            nativeHandle = first.handle
            // The live wrapper makes Godot keep the object, but the count is now 0.
            first.unreference()
        }
        guard let nativeHandle else {
            fail("The object must have a handle")
            return
        }
        let again: RefCounted? = getOrInitSwiftObject(nativeHandle: nativeHandle, ownership: .borrowed)
        assertNil(again, "An object without references must not be wrapped again")
        gi.object_destroy(nativeHandle)
    }

    /// `GD.instanceFromId` returns a plain `Object`, so Godot transfers no reference. A new wrapper for a RefCounted
    /// object must take its own, or the object has no owner after the other references go.
    public func testPlainObjectReturnTakesReferenceForNewWrapper() {
        // The object's old wrapper is dead and its release is pending.
        for make in [{ RefCounted() }, { OwnershipTestResource() }] as [() -> RefCounted] {
            var id: Int64 = 0
            do {
                id = Int64(bitPattern: UInt64(make().getInstanceId()))
            }
            do {
                guard let again = GD.instanceFromId(instanceId: id) as? RefCounted else {
                    fail("instanceFromId must return the object before its deferred release")
                    return
                }
                releasePendingObjects()
                assertEqual(again.getReferenceCount(), 1, "The new wrapper must hold its own reference")
                assertTrue(GD.instanceFromId(instanceId: id) === again, "A later lookup must return the same wrapper")
                assertEqual(again.getReferenceCount(), 1, "A lookup of an existing wrapper must not change the count")
            }
            releasePendingObjects()
            assertFalse(GD.isInstanceIdValid(id: id), "The object leaked")
        }

        // The object never had a wrapper; only a Variant owns it.
        var variant: Variant? = ClassDB.instantiate(class: "Resource")
        var rawHandle: GodotNativeObjectPointer? = nil
        if let v = variant {
            Object.selfFromVariant(&rawHandle, &v.content)
        }
        guard let rawHandle else {
            fail("Failed to extract the native handle from the Variant")
            return
        }
        let id = Int64(bitPattern: UInt64(gi.object_get_instance_id(rawHandle)))
        do {
            guard let resource = GD.instanceFromId(instanceId: id) as? Resource else {
                fail("instanceFromId must return the Resource")
                return
            }
            assertEqual(resource.getReferenceCount(), 2, "The Variant and the wrapper must hold one reference each")
            variant = nil
            assertEqual(resource.getReferenceCount(), 1, "The wrapper's reference must survive the Variant")
        }
        releasePendingObjects()
        assertFalse(GD.isInstanceIdValid(id: id), "The Resource leaked")
    }

    public func testBindScriptInstanceOnRefCountedBalancesReferences() {
        var instanceId: Int64 = 0
        do {
            // Create a native Resource with no Swift wrapper yet; `variant` holds 1 reference.
            var variant: Variant? = ClassDB.instantiate(class: "Resource")
            var rawHandle: GodotNativeObjectPointer? = nil
            if let v = variant {
                Object.selfFromVariant(&rawHandle, &v.content)
            }
            guard let handle = rawHandle else {
                fail("Failed to extract raw handle from Resource Variant")
                return
            }
            instanceId = Int64(bitPattern: UInt64(gi.object_get_instance_id(handle)))

            let bound = bindScriptInstance(ofType: ReboundScriptResource.self, to: handle)
            guard let rebound = bound as? ReboundScriptResource else {
                fail("bindScriptInstance did not return ReboundScriptResource")
                return
            }
            assertEqual(rebound.marker, 9001)
            assertEqual(rebound.getReferenceCount(), 2, "Godot Variant plus rebound Swift wrapper must hold 2 references")

            variant = nil
            assertEqual(rebound.getReferenceCount(), 1, "Dropping Variant must leave 1 reference for rebound wrapper")
        }
        releasePendingObjects()
        assertFalse(
            GD.isInstanceIdValid(id: instanceId),
            "Rebound RefCounted must be destroyed cleanly once both Variant and rebound wrapper are released"
        )
    }

    /// Binding a script instance discards the old wrapper. Godot must drop the old binding, and the native reference of
    /// the old wrapper must be released once.
    private func checkBindScriptInstance(
        _ label: String,
        replacing makeOld: () -> Resource,
        keepOldWrapper: Bool
    ) {
        var id: Int64 = 0
        #if DEBUG
        weak var oldReference: WrappedReference? = nil
        #endif
        weak var oldWrapper: Resource? = nil
        do {
            var old: Resource? = makeOld()
            guard let handle = old?.handle else {
                fail("\(label): the object must have a handle")
                return
            }
            id = Int64(bitPattern: UInt64(gi.object_get_instance_id(handle)))
            oldWrapper = old
            #if DEBUG
            oldReference = old?.wrapper
            #endif
            if !keepOldWrapper {
                old = nil
                assertTrue(GD.isInstanceIdValid(id: id), "\(label): the object must be alive until its deferred release")
            }

            guard let bound = bindScriptInstance(ofType: ReboundScriptResource.self, to: handle) as? ReboundScriptResource else {
                fail("\(label): bindScriptInstance did not return ReboundScriptResource")
                return
            }
            if let old {
                assertFalse(old.isValid, "\(label): the old wrapper must be detached")
            }
            old = nil
            releasePendingObjects()
            assertTrue(bound.isValid, "\(label): the new wrapper must survive the release of the old one")
            assertEqual(bound.getReferenceCount(), 1, "\(label): only the new wrapper must hold a reference")
            assertTrue(GD.instanceFromId(instanceId: id) === bound, "\(label): a later lookup must return the new wrapper")
            // The reference callback reaches the wrapper only through the recorded binding.
            #if DEBUG
            do {
                let variant = Variant(bound)
                assertEqual(bound.wrapper?.isStrong(), true, "\(label): Godot must report references to the new wrapper")
                _ = variant
            }
            assertEqual(bound.wrapper?.isStrong(), false, "\(label): Godot must report releases to the new wrapper")
            #endif
        }
        releasePendingObjects()
        assertFalse(GD.isInstanceIdValid(id: id), "\(label): the object leaked")
        assertNil(oldWrapper, "\(label): the old wrapper leaked")
        #if DEBUG
        assertNil(oldReference, "\(label): the old WrappedReference leaked")
        #endif
    }

    private func makeScriptResource() -> Resource {
        // Bind to a plain engine object, as a script language does.
        let resource = Resource()
        return bindScriptInstance(ofType: ReboundScriptResource.self, to: resource.handle!) as! Resource
    }

    public func testBindScriptInstanceReplacesDeadFrameworkWrapper() {
        checkBindScriptInstance("dead framework wrapper", replacing: { Resource() }, keepOldWrapper: false)
    }

    public func testBindScriptInstanceReplacesLiveFrameworkWrapper() {
        checkBindScriptInstance("live framework wrapper", replacing: { Resource() }, keepOldWrapper: true)
    }

    public func testBindScriptInstanceReplacesDeadScriptInstance() {
        checkBindScriptInstance("dead script instance", replacing: makeScriptResource, keepOldWrapper: false)
    }

    public func testBindScriptInstanceReplacesLiveScriptInstance() {
        checkBindScriptInstance("live script instance", replacing: makeScriptResource, keepOldWrapper: true)
    }

    // MARK: Overlapping _getPropertyList snapshots & nil-safe free

    public func testOverlappingPropertyListSnapshotsAndNilFree() {
        #if DEBUG
        let node = DynamicPropertyListNode()
        defer { node.queueFree() }

        guard let wrapper = node.wrapper else {
            fail("DynamicPropertyListNode must have a WrappedReference")
            return
        }
        let instancePtr = Unmanaged.passUnretained(wrapper).toOpaque()

        var count1: UInt32 = 0
        guard let list1 = propertyListFunc(ptr: instancePtr, countPtr: &count1) else {
            fail("First propertyListFunc returned nil")
            return
        }
        assertEqual(count1, 1)
        assertEqual(node.activePropertyLists.count, 1)

        // Grow the dynamic property list while list1 is still alive.
        node.dynamicNames = ["First", "Second", "Third"]
        var count2: UInt32 = 0
        guard let list2 = propertyListFunc(ptr: instancePtr, countPtr: &count2) else {
            fail("Second propertyListFunc returned nil")
            return
        }
        assertEqual(count2, 3)
        assertEqual(node.activePropertyLists.count, 2)

        // Earlier snapshot must remain intact while the second snapshot is live and after freeing it.
        assertEqual(StringName(fromPtr: list1[0].name), "Alpha")
        assertEqual(StringName(fromPtr: list2[2].name), "Third")

        propertyListFreeFunc2(ptr: instancePtr, list: list2, count: count2)
        assertEqual(node.activePropertyLists.count, 1)
        assertEqual(StringName(fromPtr: list1[0].name), "Alpha")

        // Godot may call the free callback with a nil list pointer; this must be a safe no-op.
        propertyListFreeFunc2(ptr: instancePtr, list: nil, count: 0)
        assertEqual(node.activePropertyLists.count, 1)

        propertyListFreeFunc2(ptr: instancePtr, list: list1, count: count1)
        assertEqual(node.activePropertyLists.count, 0)
        #endif
    }
}
