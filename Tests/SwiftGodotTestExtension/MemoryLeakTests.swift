import SwiftGodot



struct Foo: Codable {
    var myInt: Int
    var myText: String
    var myIntArray: [Int]
}

struct FooN: Codable {
    var myInt: Int
    var myText: String
    var myFoo: [Foo]
}

protocol GodotEncodingContainer {
    var data: Variant? { get }
}

extension Vector2: Codable {
    enum CodingKeys: String, CodingKey {
        case x
        case y
    }

    public init (from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let x = try values.decode(Float.self, forKey: .x)
        let y = try values.decode(Float.self, forKey: .y)
        self.init (x: x, y: y)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(x, forKey: .x)
        try container.encode(y, forKey: .y)
    }
}

/// Notes on encoding:
///   - Int8 is encoded as an Int
class GodotEncoder: Encoder {
    var codingPath: [any CodingKey] = []
    var userInfo: [CodingUserInfoKey : Any] = [:]
    var container: GodotEncodingContainer? = nil

    init () {

    }

    func container<Key>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> where Key : CodingKey {

        let container = GodotKeyedContainer<Key>(codingPath: codingPath, userInfo: userInfo)
        self.container = container
        return KeyedEncodingContainer(container)
    }

    var data: Variant? {
        return container?.data
    }

    func encode(key codingKey: [CodingKey], value: Variant) {
        let _ = codingKey.map { $0.stringValue }.joined(separator: ".") //rename '_' to 'key' when using commented-out code below
        fatalError()
        //dict [key] = value
//        _ = key
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        let container = GodotUnkeyedContainer(codingPath: codingPath, userInfo: userInfo)
        self.container = container
        return container
    }

    func singleValueContainer() -> any SingleValueEncodingContainer {
        let container = GodotSingleValueContainer(codingPath: codingPath, userInfo: userInfo)
        self.container = container
        return container
    }

    class GodotKeyedContainer<Key:CodingKey>: KeyedEncodingContainerProtocol, GodotEncodingContainer {
        func encodeNil(forKey key: Key) throws {
            let _ = self.nestedSingleValueContainer(forKey: key) //rename '_' to 'container' when using commented-out code below
            fatalError()
            //try container.encode(Variant())
//            _ = container
        }

        var codingPath: [any CodingKey] = []
        var userInfo: [CodingUserInfoKey: Any]
        var storage: [String:GodotEncodingContainer] = [:]

        var data: Variant? {
            let dict = VariantDictionary()
            for (k,v) in storage {
                dict[k] = v.data
            }
            
            return Variant(dict)
        }

        init (codingPath: [any CodingKey], userInfo: [CodingUserInfoKey: Any]) {
            self.codingPath = codingPath
            self.userInfo = userInfo
        }

        func encode(_ value: String, forKey key: Key) throws {
            let container = self.nestedSingleValueContainer(forKey: key)
            try container.encode(value)
            self.storage[key.stringValue] = container
        }

        func encode(_ value: Int, forKey key: Key) throws {
            let container = self.nestedSingleValueContainer(forKey: key)
            try container.encode(value)
            self.storage[key.stringValue] = container
        }

        func nestedSingleValueContainer(forKey key: Key)
            -> GodotSingleValueContainer
        {
            let container = GodotSingleValueContainer(
                codingPath: self.codingPath + [key],
                userInfo: self.userInfo
            )
            return container
        }

        func encode<T>(_ value: T, forKey key: Key) throws where T : Encodable {
            let container = self.nestedSingleValueContainer(forKey: key)
            try container.encode(value)
            self.storage[key.stringValue] = container

        }

        func nestedContainer<NestedKey>(keyedBy keyType: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> where NestedKey : CodingKey {
            fatalError()
        }

        func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
            fatalError()
        }

        func superEncoder() -> any Encoder {
            fatalError()
        }

        func superEncoder(forKey key: Key) -> any Encoder {
            fatalError()
        }
    }

    class GodotUnkeyedContainer: UnkeyedEncodingContainer, GodotEncodingContainer {
        var codingPath: [any CodingKey] = []
        var userInfo: [CodingUserInfoKey: Any]

        var storage = VariantArray()

        var data: Variant? {
            return Variant(storage)
        }

        init (codingPath: [any CodingKey], userInfo: [CodingUserInfoKey: Any]) {
            self.codingPath = codingPath
            self.userInfo = userInfo
        }

        var count: Int {
            Int(storage.size())
        }

        func encode(_ value: String) throws {
            fatalError()
        }

        func encode(_ value: Double) throws {
            fatalError()
        }

        func encode(_ value: Float) throws {
            fatalError()
        }

        func encode(_ value: Int) throws {
            fatalError()
        }

        func encode(_ value: Int8) throws {
            fatalError()
        }

        func encode(_ value: Int16) throws {
            fatalError()
        }

        func encode(_ value: Int32) throws {
            fatalError()
        }

        func encode(_ value: Int64) throws {
            fatalError()
        }

        func encode(_ value: UInt) throws {
            fatalError()
        }

        func encode(_ value: UInt8) throws {
            fatalError()
        }

        func encode(_ value: UInt16) throws {
            fatalError()
        }

        func encode(_ value: UInt32) throws {
            fatalError()
        }

        func encode(_ value: UInt64) throws {
            fatalError()
        }

        func encode<T>(_ value: T) throws where T: Encodable {
            let base = Int(storage.size())


            if let v = value as? Array<Encodable> {
                _ = storage.resize(size: storage.size () + Int64(v.count))
                for i in 0..<v.count {
                    let v = v [i]
                    let nested = GodotSingleValueContainer(codingPath: codingPath, userInfo: userInfo)
                    try nested.encode(v)
                    storage [base+i] = nested.data
                }
            } else {
                _ = storage.resize(size: storage.size () + 1)
                let nested = GodotSingleValueContainer(codingPath: codingPath, userInfo: userInfo)
                try nested.encode (value)
                storage [base] = nested.data
            }
        }

        func encode(_ value: Bool) throws {
            fatalError()
        }

        private struct IndexedCodingKey: CodingKey {
            let intValue: Int?
            let stringValue: String

            init?(intValue: Int) {
                self.intValue = intValue
                self.stringValue = intValue.description
            }

            init?(stringValue: String) {
                return nil
            }
        }

        func encodeNil() throws {
            fatalError()
        }

        func nestedContainer<NestedKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> where NestedKey : CodingKey {
            fatalError()
        }

        func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer {
            fatalError()
        }

        func superEncoder() -> any Encoder {
            fatalError()
        }


    }

    class GodotSingleValueContainer: SingleValueEncodingContainer, GodotEncodingContainer {
        func encode<T>(_ value: T) throws where T : Encodable {
            if value is Array<Any> {
                let container = GodotUnkeyedContainer (codingPath: codingPath, userInfo: userInfo)
                try container.encode(value)
                self.value = container.data
            } else if let i = value as? Int {
                try self.encode(i)
            } else if let str = value as? String {
                try self.encode(str)
            } else {
                let nested = GodotEncoder()
                try value.encode(to: nested)
                self.value = nested.container?.data
            }
        }

        enum foo: Error {
            case nope
        }

        var codingPath: [any CodingKey] = []
        var userInfo: [CodingUserInfoKey: Any]
        var value: Variant?

        var data: Variant? {
            value
        }

        init (codingPath: [any CodingKey], userInfo: [CodingUserInfoKey: Any]) {
            self.codingPath = codingPath
            self.userInfo = userInfo
        }

        func encodeNil() throws {
            fatalError()
        }

        func encode(_ value: Bool) throws {
            fatalError()
        }

        func encode(_ value: String) throws {
            self.value = Variant(value)
        }

        func encode(_ value: Double) throws {
            fatalError()
        }

        func encode(_ value: Float) throws {
            fatalError()
        }

        func encode(_ value: Int) throws {
            self.value = Variant(Int(value))
        }

        func encode(_ value: Int8) throws {
            fatalError()
        }

        func encode(_ value: Int16) throws {
            fatalError()
        }

        func encode(_ value: Int32) throws {
            fatalError()
        }

        func encode(_ value: Int64) throws {
            fatalError()
        }

        func encode(_ value: UInt) throws {
            fatalError()
        }

        func encode(_ value: UInt8) throws {
            fatalError()
        }

        func encode(_ value: UInt16) throws {
            fatalError()
        }

        func encode(_ value: UInt32) throws {
            fatalError()
        }

        func encode(_ value: UInt64) throws {
            fatalError()
        }
    }
}

@SwiftGodotTestSuite
final class MemoryLeakTests {
    public static var registeredTypes: [Object.Type] { [TestPropList.self] }

    /// Check that `body` doesn't leak. Or ensure that something is leaking, if `useUnoReverseCard` is true
    @discardableResult
    func checkLeaks(useUnoReverseCard: Bool = false, _ body: () -> Void) -> Double {
        releasePendingObjects()
        let beforeO = Performance.getMonitor(.objectCount)
        let beforeR = Performance.getMonitor(.objectResourceCount)
        let before = Performance.getMonitor(.memoryStatic)
        body()
        releasePendingObjects()
        let afterO = Performance.getMonitor(.objectCount)
        let afterR = Performance.getMonitor(.objectResourceCount)
        let after = Performance.getMonitor(.memoryStatic)


        if useUnoReverseCard {
            assertNotEqual(before, after, "It should leak!")
        } else {
            print("object count=\(afterO-beforeO), resource count=\(afterR-beforeR), leaked \(after - before) bytes")
            assertEqual(before, after, "Leaked \(after - before) bytes")
        }
        return after-before
    }

    /// A plain `Array` return gets constructed storage (see `returnNeedsConstructedArrayStorage`
    /// in the generator). Godot must release that empty array, both when it assigns the result
    /// (`Shortcut.events`) and when it resizes it in place (`Animation.methodTrackGetParams`).
    func test_array_return_storage_leak() {
        let shortcut = Shortcut()
        let events = VariantArray()
        events.append(Variant(InputEventKey()))
        shortcut.events = events

        let animation = Animation()
        let track = animation.addTrack(type: .method)
        let key = VariantDictionary()
        key["method"] = Variant(StringName("play"))
        let args = VariantArray()
        args.append(Variant(3))
        key["args"] = Variant(args)
        let keyIdx = animation.trackInsertKey(trackIdx: track, time: 0, key: Variant(key))
        assertTrue(keyIdx >= 0, "Godot accepted the method key")

        func oneIteration() {
            assertEqual(shortcut.events.count, 1)
            assertEqual(animation.methodTrackGetParams(trackIdx: track, keyIdx: 0).count, 1)
        }

        // Warm-up, in case the code path performs one-time permanent allocations.
        for _ in 0 ..< 5 {
            oneIteration()
        }

        checkLeaks {
            for _ in 0 ..< 100 {
                oneIteration()
            }
        }
    }

    /// Repeatedly reading a `Ref<T>`-returning Godot API while the wrapper is alive must
    /// release the extra return-slot reference and leak neither objects nor memory.
    func test_repeated_refcounted_api_return_leak() {
        let sprite = Sprite2D()
        defer {
            sprite.queueFree()
        }
        let texture = ImageTexture()
        sprite.texture = texture
        let expectedTextureRc = texture.getReferenceCount()

        let preloader = ResourcePreloader()
        defer {
            preloader.queueFree()
        }
        let material = ShaderMaterial()
        preloader.addResource(name: "mat", resource: material)
        let expectedMaterialRc = material.getReferenceCount()

        let keyEvent = InputEventKey()

        func oneIteration() {
            let t = sprite.texture
            assertTrue(t === texture)
            let m = preloader.getResource(name: "mat")
            assertTrue(m === material)
            _ = keyEvent.xformedBy(xform: .identity)
        }

        for _ in 0 ..< 10 {
            oneIteration()
        }
        releasePendingObjects()

        checkLeaks {
            for _ in 0 ..< 1_000 {
                oneIteration()
            }
        }

        assertEqual(texture.getReferenceCount(), expectedTextureRc)
        assertEqual(material.getReferenceCount(), expectedMaterialRc)
    }

    /// Async counterpart of ``checkLeaks(useUnoReverseCard:_:)``.
    ///
    /// Reports the object-count delta separately from the byte delta: awaiting a signal
    /// used to allocate a `SignalProxy` object per await and never free it, so the object
    /// count is the number that directly pins that regression.
    @GodotMainActor
    @discardableResult
    func checkLeaksAsync(_ body: () async throws -> Void) async rethrows -> Double {
        releasePendingObjects()
        let beforeO = Performance.getMonitor(.objectCount)
        let before = Performance.getMonitor(.memoryStatic)

        try await body()

        releasePendingObjects()
        let afterO = Performance.getMonitor(.objectCount)
        let after = Performance.getMonitor(.memoryStatic)

        print("object count=\(afterO - beforeO), leaked \(after - before) bytes")
        assertEqual(beforeO, afterO, "Leaked \(afterO - beforeO) Godot objects")
        assertEqual(before, after, "Leaked \(after - before) bytes")
        return after - before
    }

    /// A completed await must leave nothing behind.
    ///
    /// This is the regression test for the `SignalProxy` leak: the old implementation
    /// allocated one plain `Object` per await and, because a non-`RefCounted` object is
    /// only released by an explicit `free()` that nothing ever called, leaked it even
    /// when the signal fired normally.
    @GodotMainActor
    public func test_await_signal_leak() async throws {
        let node = Node()
        defer { node.queueFree() }

        func oneIteration() async throws {
            emitLater { node.ready.emit() }
            try await node.ready.emitted
        }

        // Warm-up, in case the code path performs one-time permanent allocations.
        for _ in 0 ..< 5 {
            try await oneIteration()
        }

        try await checkLeaksAsync {
            for _ in 0 ..< 50 {
                try await oneIteration()
            }
        }
    }

    /// A completed builtin await must release its stored connection token.
    @GodotMainActor
    public func test_await_builtin_signal_leak() async throws {
        let node = Node()
        defer { node.queueFree() }
        let signal = Signal(object: node, signal: "ready")

        func oneIteration() async throws {
            emitLater { node.ready.emit() }
            _ = try await signal.emitted
        }

        for _ in 0 ..< 5 {
            try await oneIteration()
        }

        try await checkLeaksAsync {
            for _ in 0 ..< 50 {
                try await oneIteration()
            }
        }
    }

    /// An await that carries a payload must not retain the payload either.
    @GodotMainActor
    public func test_await_signal_with_arguments_leak() async throws {
        let node = Node()
        defer { node.queueFree() }

        func oneIteration() async throws {
            emitLater { node.childExitingTree.emit(node) }
            _ = try await node.childExitingTree.emitted
        }

        for _ in 0 ..< 5 {
            try await oneIteration()
        }

        try await checkLeaksAsync {
            for _ in 0 ..< 50 {
                try await oneIteration()
            }
        }
    }

    /// A cancelled await must clean up as thoroughly as a completed one.
    ///
    /// This is the path the deprecation notice was about: cancelling used to be
    /// impossible, so an abandoned wait held its continuation - and everything the
    /// coroutine had captured - forever.
    @GodotMainActor
    public func test_await_signal_cancellation_leak() async throws {
        let node = Node()
        defer { node.queueFree() }

        func oneIteration() async {
            let task = Task { @GodotMainActor in
                try await node.ready.emitted
            }
            // Let the task reach its suspension point, so cancellation has something
            // real to tear down rather than arriving before the connection exists.
            await Task.yield()
            task.cancel()
            _ = try? await task.value
        }

        for _ in 0 ..< 5 {
            await oneIteration()
        }

        try await checkLeaksAsync {
            for _ in 0 ..< 50 {
                await oneIteration()
            }
        }

        assertEqual(node.getSignalConnectionList(signal: "ready").count, 0,
                    "cancelled awaits should leave no connections behind")
    }

    public func testThatItLeaksIndeed() {
        let array = VariantArray()
        
        checkLeaks(useUnoReverseCard: true) {
            array.append(Variant(10))
        }
    }

    public func test_513_leak1() {
        func oneIteration(object: Object) {
            let list = object.getPropertyList()
            let it = list.makeIterator()
            for prop: VariantDictionary? in it {
                _ = prop
            }
        }

        let object = Object()

        // Warm-up the code path in case it performs any one-time permanent allocations.
        oneIteration(object: object)
        
        checkLeaks {
            for _ in 0 ..< 1_000 {
                oneIteration(object: object)
            }
        }

        object.free()
    }

    public func testRefCountedLeak() {
        func oneIteration() {
            let _ = SwiftGodot.RefCounted()
        }

        // Warm-up the code path in case it performs any one-time permanent allocations.

        let n = 100
        for _ in 0..<n {
            oneIteration()
        }
        releasePendingObjects()
        printSwiftGodotStats()

        checkLeaks {
            for _ in 0 ..< n { // 771 {
                oneIteration()
            }
        }
        printSwiftGodotStats()
    }

    public func test_513_leak2() {

        func oneIteration(bytes: PackedByteArray) {
            let image0 = SwiftGodot.Image()
            let variant = Variant(image0)
            let image: SwiftGodot.Image = variant.asObject()!
            _ = image.loadPngFromBuffer(bytes)
        }

        let bytes = PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 1, 3, 0, 0, 0, 37, 219, 86, 202, 0, 0, 0, 3, 80, 76, 84, 69, 0, 0, 0, 167, 122, 61, 218, 0, 0, 0, 1, 116, 82, 78, 83, 0, 64, 230, 216, 102, 0, 0, 0, 10, 73, 68, 65, 84, 8, 215, 99, 96, 0, 0, 0, 2, 0, 1, 226, 33, 188, 51, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130])

        // Warm-up the code path in case it performs any one-time permanent allocations.
        let n = 10000
        for _ in 0..<n {
            oneIteration(bytes: bytes)
        }
        releasePendingObjects()

        checkLeaks {
            for _ in 0 ..< n {
                oneIteration(bytes: bytes)
            }
        }
    }

    public func test_541_leak() {
        checkLeaks {
            for _ in 0...1_000 {
                let _ = Variant("daosdoasodasoda")
            }
        }
    }

    public func test_unsafe_strings_leaks() {
        checkLeaks {
            for _ in 0...1_000 {
                var string = ""
                for i in 0...Int.random(in: 10...15) {
                    string += "\(i)"
                }
                
                let a = GString(string)
                let b = StringName(string)
                let c = Variant(a)
                let d = FastVariant(a)
                let e = Variant(string)
                let f = FastVariant(string)
                let g = Variant(b)
                let h = FastVariant(b)
                                
                assertEqual(a.description, string)
                assertEqual(b.description, string)
                assertEqual(c.to(String.self), string)
                assertEqual(d.to(String.self), string)
                assertEqual(e.description, string)
                assertEqual(f.description, string)
                assertEqual(g.to(String.self), string)
                assertEqual(h.to(String.self), string)                
            }
        }
    }

    public func test_544_leak() {
        let string = "Hello, World!"
        let variant = Variant(string)

        // https://docs.godotengine.org/en/stable/classes/class_string.html#class-string-method-left
        let methodName = StringName("left")

        checkLeaks {
            for _ in 0 ..< 2_000 {
                let _ = variant.call(method: methodName, Variant(2))
            }
        }
    }

    public func test_543_leak() {
        let string = "Hello, World!"
        let variant = Variant(string)

        checkLeaks {
            for _ in 0 ..< 2000 {
                _ = variant[0]
            }
        }
    }

    public func test_array_leaks() {
        let array = VariantArray()
        array.append(Variant("S"))
        array.append(Variant("M"))
        
        checkLeaks {
            assertEqual(array[0], Variant("S"))
            
            for _ in 0 ..< 1_000 {
                array[0] = Variant("T")
                _ = array[1]
            }
        }
        
        assertEqual(array[0], Variant("T"))
        
        let variant = Variant(array)
        
        checkLeaks {
            assertEqual(variant[0], Variant("T"))
            
            for _ in 0 ..< 1_000 {
                variant[0] = Variant("U")
                variant[1] = Variant("K")
            }
            
            assertEqual(variant[1], Variant("K"))
        }
        
        assertEqual(variant[0], Variant("U"))
    }

    public func test_emit_signal_leak() {
        let object = Object()
        let signal = SignalWithNoArguments("some_random_name")
        
        checkLeaks {
            for _ in 0 ..< 200 {
                _ = object.emit(signal: signal)
            }
        }

        object.free()
    }

    public func test_gstring_string_variant_leak() {
        let gstrFoo = GString("Foo")
        
        checkLeaks {
            for _ in 0 ..< 200 {
                let strFoo = String(gstrFoo)
                let varFoo = Variant(gstrFoo)
                let strFoo0 = varFoo.description
                guard let gstrFoo0 = GString(varFoo) else {
                    fail()
                    
                    return
                }
                let strFoo1 = String(gstrFoo0)
                _ = [strFoo, strFoo0, strFoo1] // suppress unused warnings
            }
        }
        
        checkLeaks {
            for _ in 0 ..< 200 {
                let gstrBar = GString("Bar")
                
                let strBar = String(gstrBar)
                let varBar = Variant(gstrBar)
                let strBar0 = varBar.description
                guard let gstrBar0 = GString(varBar) else {
                    fail()
                    
                    return
                }
                let strBar1 = String(gstrBar0)
                _ = [strBar, strBar0, strBar1] // suppress unused warnings
            }
        }
    }

    public func test_551_leak() {
        checkLeaks {
            for i in 0 ..< 200 {
                let str = GD.str(arg1: Variant(i))
                assertEqual("\(i)", str)
            }
        }
    }

    public func test_552_leak() {
        checkLeaks {
            for _ in 0 ..< 200 {
                let object = Object()
                let methodName = StringName("get_method_list")
                _ = object.call(method: methodName)
                object.free()
            }
        }
    }

    public func test_godot_string_description_leak() {
        var buffer: String = ""
        checkLeaks {
            let string = GString("A")
            for _ in 0..<100 {
                buffer += string.description
            }
        }
    }

    public func test_godot_string_from_variant_leak() {
        var buffer: String = ""
        let variant = Variant("A")
        checkLeaks {
            for _ in 0 ..< 100 {
                guard let gstring = GString(variant) else {
                    fail()
                    break
                }
                
                buffer += gstring.description
            }
        }
    }

    public func test_531_crash_or_leak() {
        var buffer: String = ""
        checkLeaks {
            let g = GodotEncoder()
            let foon = FooN(myInt: 9, myText: "nine", myFoo: [
                Foo(myInt: 10, myText: "Nested1", myIntArray: [1,1,1]),
                Foo(myInt: 30, myText: "Nested2", myIntArray: [2,2,2])])
            try? foon.encode(to: g)
            
            buffer += g.data?.description ?? "nil"
        }
    }

    public func test_dictionary_leaks() {
        checkLeaks {
            let dictionary = VariantDictionary()
            
            for i in 0 ..< 1_000 {
                let variant = Variant("value\(i)")
                dictionary["key\(i * 2)"] = variant
                dictionary["key\(i * 2 + 1)"] = variant
            }
            
            for i in 0 ..< 1_000 {
                let key = "key\(Int.random(in: 0 ..< 2_000))"
                let value = dictionary[key]                
                dictionary["key\(i * 2)"] = value
            }
            
            for i in 0 ..< 1_000 {
                _ = dictionary.erase(key: Variant("\(i * 2)"))
            }
            
            dictionary.clear()
        }
    }
    
    public func test_propertylist_leaks() {
        let node = TestPropList()
        defer { node.queueFree() }
        assertTrue(node.propertyCanRevert(property: "Special"))
        checkLeaks {
            _ = node.getPropertyList()
            _ = node.propertyCanRevert(property: "Special")
            _ = node.propertyGetRevert(property: "Special")
            _ = node.get(property: "Special")
            node.set(property: "Special", value: Variant(100))
        }
    }
}
