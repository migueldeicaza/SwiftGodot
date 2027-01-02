//
//  Wrapped.swift
//
//  Created by Miguel de Icaza on 3/28/23.
//
// This is the base class for all types that Godot calls "Classes", as
// opposed to their "Built-ins".   The built-ins are a mix of structs and
// classes that have all of their payload inlined - and just differ on
// their moving semantics.
//
// The generated Godot classes can be subclassed by the user, and their
// state is preserved if the object is passed to Godot, and later it is
// resurfaced to the Swift universe.
//
// We ensure that all Godot objects that are surfaced to Swift retain their
// identity.  So we keep a table of every surfaced Godot object into Swift.
//
#if canImport(AppKit) || canImport(UIKit)
import Foundation
#endif
import Foundation
import GDExtension

func pd (_ str: String) {
    #if false
    print("anothr")
    print ("SwiftGodot: \(str)")
    #endif
}
#if DEBUG_INSTANCES
var xmap: [UnsafeRawPointer: String] = [:]
#endif

/// Describes the role of a Swift wrapper.
///
/// This enum is about construction context, not pointer ownership.
/// It answers where the initialization request came from.
///
/// Use this to decide wrapper/binding setup behavior for a new instance.
/// Do not use it to infer whether the surfaced object pointer is borrowed,
/// comes from an owned `Ref<>`, or already carries a return-slot lifetime.
/// That is handled separately by ``ReturnedObjectOwnership``.
enum InitOrigin {
    /// Directly from Swift
    /// For example: `let object = Object()`
    ///
    /// Swift constructs the native object first and then wraps it.
    case swift
    
    /// The object surfaced from Godot and Swift is wrapping an existing native instance.
    ///
    /// This includes paths such as:
    /// - unwrapping a ``Variant``
    /// - receiving a method return value
    /// - adopting another engine-originated object pointer
    ///
    /// This case does not imply a single ownership policy; surfaced objects may
    /// still be borrowed, come from an owned `Ref<>`, or arrive through a normal
    /// Godot API return slot.
    case godot

    /// Constructed by Godot (from GDScript) in `createFunc`
    ///
    /// Godot is creating one of our registered Swift user types and calls back
    /// into Swift to materialize the wrapper and user instance.
    case gdscript

    /// Swift is adopting a raw pointer to an object that this runtime did not create,
    /// through `init(nativeHandle:)`.
    ///
    /// This is `.swift` as far as reference counting goes - that API has always taken the
    /// initial reference on a `RefCounted` adopted this way - but not as far as instance
    /// bindings go, which is why it is a case of its own.  See ``constructedHere``.
    case adoptedHandle
}

extension InitOrigin {
    /// Whether this runtime created the native object, and may therefore claim it with
    /// `object_set_instance_binding`.
    ///
    /// Godot reserves that call for the extension that creates the object: it writes the
    /// creating extension's slot and refuses a second live write.  A runtime that merely wraps
    /// somebody else's object records its wrapper with `object_get_instance_binding` instead,
    /// which keys by extension token and appends, so several runtimes can wrap one object.
    ///
    /// This matters as soon as two GDExtensions built against SwiftGodot are live in one
    /// process, and to the host application in an embedded build, which is a runtime like any
    /// other as far as bindings are concerned.
    var constructedHere: Bool {
        switch self {
        case .swift, .gdscript:
            return true
        case .godot, .adoptedHandle:
            return false
        }
    }

    /// Whether a `RefCounted` wrapper built with this origin takes the initial reference.
    var takesInitialReference: Bool {
        switch self {
        case .swift, .gdscript, .adoptedHandle:
            return true
        case .godot:
            return false
        }
    }
}

/// Opaque pointer representing Godot `Object *`
public typealias GodotNativeObjectPointer = UnsafeMutableRawPointer

/// Just pass it to `super.init`.
public struct InitContext {
    let handle: GodotNativeObjectPointer
    let origin: InitOrigin
    /// True when `handle` already carries Swift's claimed initial reference
    /// (constructed via Godot 4.7+'s `classdb_construct_object3`, where `count=1, count_init=0`).
    let ownsInitialReference: Bool
    /// True when `Wrapped.init` / `RefCounted.init` must send `NOTIFICATION_POSTINITIALIZE`
    /// (used by ``createObject(className:)``).
    let notifyPostinitialize: Bool

    init(
        handle: GodotNativeObjectPointer,
        origin: InitOrigin,
        ownsInitialReference: Bool = false,
        notifyPostinitialize: Bool = false
    ) {
        self.handle = handle
        self.origin = origin
        self.ownsInitialReference = ownsInitialReference
        self.notifyPostinitialize = notifyPostinitialize
    }

    var takesInitialReference: Bool {
        origin.takesInitialReference && !ownsInitialReference
    }

    /// Creates a new object of the specified className and returns an InitContext that you can
    /// use to call your constructor
    public static func createObject(className: StringName) -> InitContext? {
        guard let constructed = constructNativeObject(className: className) else {
            return nil
        }
        return InitContext(
            handle: constructed.handle,
            origin: .swift,
            ownsInitialReference: constructed.ownsInitialReference,
            notifyPostinitialize: true
        )
    }
}

private func constructNativeObject(className: StringName) -> (handle: GodotNativeObjectPointer, ownsInitialReference: Bool)? {
    var copy = className
    switch gi.classdb_construct_object {
    case .v3(let fn):
        guard let handle = fn(&copy.content) else { return nil }
        return (handle, ownsInitialReference: true)
    case .v2(let fn):
        guard let handle = fn(&copy.content) else { return nil }
        return (handle, ownsInitialReference: false)
    }
}

func _notifyPostinitialize(_ object: Wrapped) {
    if let obj = object as? Object {
        obj.notification(what: Int32(Object.notificationPostinitialize), reversed: false)
    }
}

/// Owns a property-list C buffer and the `PropertyInfoStorage` backing its strings.
/// Automatically frees its buffer on `deinit`, so early returns in `Wrapped.deinit`
/// can never leak property-list memory.
final class PropertyListSnapshot {
    let storage: [PropertyInfoStorage]
    let buffer: UnsafeMutableBufferPointer<GDExtensionPropertyInfo>

    init(storage: [PropertyInfoStorage], buffer: UnsafeMutableBufferPointer<GDExtensionPropertyInfo>) {
        self.storage = storage
        self.buffer = buffer
    }

    deinit {
        buffer.deinitialize()
        buffer.deallocate()
    }
}

#if DEBUG
private let skippedVirtualOverrideLock = NIOLock()
private var skippedVirtualOverrideWarnings = Set<String>()
#endif

@_spi(SwiftGodotRuntimePrivate)
public func _warnSkippedVirtualOverride(
    className: String,
    methodName: String,
    expectedHash: UInt32,
    actualHash: UInt32
) {
    #if DEBUG
    let key = "\(className).\(methodName)#\(actualHash)"
    let shouldWarn = skippedVirtualOverrideLock.withLock {
        skippedVirtualOverrideWarnings.insert(key).inserted
    }
    if shouldWarn {
        GD.pushWarning("SwiftGodot: skipping virtual override \(className).\(methodName) because the running Godot (\(godotVersion)) passed signature hash \(actualHash), expected \(expectedHash)")
    }
    #endif
}

///
/// The base class for all class bindings in Godot, you should not have
/// to instantiate or subclass this class directly - there are better options
/// in the hierarchy.
///
/// Wrapped implements Equatable based on an identity based on the
/// pointer to the Godot native object and also implements the Identifiable
/// protocol using this pointer.
///
/// Wrapped manages the lifecycle of these objects, and in the event that an
/// object in the Godot world has been disposed, the handle in the Wrapped
/// object will be cleared - you can detect this condition by calling `isValid`
/// on the object.
///
/// # State Management
///
/// Wrapped manages the lifecycle of these objects, and in the event that an
/// object in the Godot world has been disposed, the handle in the Wrapped
/// object will be cleared - you can detect this condition by calling `isValid`
/// on the object.
///
/// Wrapped subclasses come in two forms: straight bindings to the Godot
/// API which are used to expose capabilities to developers.   These objects, referred
/// to as Framework types do not have any additional state associated in
/// Swift.
///
/// When user subclass Wrapped, they might have state associated with them,
/// so those objects are preserved and are not thrown away until they are
/// explicitly relinquished by both Godot and any references you might hold to
/// them.   These are known as User types.   Objects can be subclassed either
/// to attach additional runtime information, or to override methods (we follow
/// the Godot conventions and the methods are prefixed with an underscore).
///
/// # LifeCycle
///
/// Some special handling is done for different objects in the Godot hierarchy.
/// The way we now handle the lifecycle of Godot objects in Swift is the following:
/// If an object is not a RefCounted, we keep a strong reference to it, so that only
/// a call to the appropriate free method can delete the object.
///
/// If an object is a RefCounted, we keep track of the reference()/unreference() calls
/// to it, and we keep a weak reference to it if there are no references to it in Godot,
/// otherwise we keep a strong reference to it. This guarantees that the object can
/// still be deleted when no reference to it exists anymore, while making sure that
/// subtyped objects keep their state on the Swift side throughout the Godot object's
/// lifetime. As the Swift wrapper also increases the reference count of the
/// RefCounted, this means that once a RefCounted is passed to the Swift side, that
/// Godot object will always be destroyed by the Swift wrapper eventually.
///
/// When a user-subclass `Resource` wrapper dies, its native reference is released on
/// the deferred queue, and the resource leaves `ResourceCache` immediately in `deinit`.
/// A load of the same path before the flush therefore parses the file again rather than
/// reusing a native object whose Swift state is gone.
///
/// # Type Registration
///
/// Any subclass ends up calling the Wrapped(StringName) constructor which
/// provides the name of the most-derived framework type, and this constructor
/// determines whether this is a Framework type or a user type.
///
/// To register User types with the framework make sure you call the
/// `register<T: Object> (type: T.Type)` method like this:
///
/// `register (type: MySpinningCube.self)`
///
/// If you do not call this method, many of the overloads that Godot would
/// call you back on will not be invoked.
open class Wrapped: Equatable, Identifiable, Hashable {
    /// Points to the underlying object
    ///
    /// Every generated method reads this before calling into Godot, so it's `final` and unchecked for
    /// exclusivity. Callers in other modules then load the field directly, instead of calling its getter
    /// through a dispatch thunk and `swift_beginAccess`. Dynamic exclusivity checks only see accesses on
    /// the current thread, and nothing reads this while writing it.
    @exclusivity(unchecked)
    public final var handle: GodotNativeObjectPointer?

    private let instanceId: GDObjectInstanceID
    fileprivate let domainId: UInt8
    
    weak var wrapper: WrappedReference?
    
    #if SWIFTGODOT_WITH_MULTI_PROCESS
    public static var fcallbacks = OpaquePointer (UnsafeRawPointer (&Wrapped.bindingCallback))
    public static var ucallbacks = OpaquePointer (UnsafeRawPointer (&Wrapped.bindingCallback))
    #else
    public static var fcallbacks = OpaquePointer (UnsafeRawPointer (&Wrapped.frameworkTypeBindingCallback))
    public static var ucallbacks = OpaquePointer (UnsafeRawPointer (&Wrapped.userTypeBindingCallback))
    #endif
    #if !SWIFTGODOT_WITH_MULTI_PROCESS
    public static var deferred: Callable? = nil
    #endif

    // Active property-list snapshots returned to Godot, keyed by buffer pointer so overlapping
    // `_getPropertyList` calls never free an earlier snapshot prematurely, and released
    // automatically by `PropertyListSnapshot.deinit` on every `Wrapped.deinit` return path.
    var activePropertyLists: [UnsafePointer<GDExtensionPropertyInfo>: PropertyListSnapshot] = [:]
    
    /// Conformance to Identifiable by using the native handle to the object
    public var id: Int { Int (bitPattern: handle) }
    
    public static func == (lhs: Wrapped, rhs: Wrapped) -> Bool {
        return lhs.handle == rhs.handle
    }
    
    public func hash(into hasher: inout Hasher) {
        hasher.combine(handle)
    }
    
    /// This method returns the list of StringNames for methods that the class overwrites, and
    /// is necessary to ensure that Godot knows which methods have been overwritten, and which
    /// ones Godot will provide a default behavior for.
    ///
    /// This is necessary because the Godot overwrite method does not surface a "base" behavior
    /// that can be called into.  Instead Godot relies on the "Is the method implemented or not"
    /// to make this determination.
    ///
    /// If you are not using the `@Godot` macro, you should overwrite this function and return
    /// the StringNames for the functions you override, like in this example, where we indicate
    /// that we override the Godot `_has_point` method:
    ///
    /// ```
    /// open override func implementedOverrides() -> [StringName] {
    ///     return super.implementedOverrides + [StringName ("_has_point")]
    /// }
    /// ```
    open class func implementedOverrides() -> [StringName] {
        []
    }

    /// Whether this class overrides `_notification(code:reversed:)`.
    ///
    /// Godot calls a class's notification callback for every notification its objects get, several per
    /// frame for each processing node (`NOTIFICATION_PROCESS`, `NOTIFICATION_PHYSICS_PROCESS`…), so
    /// SwiftGodot only registers one for classes that override `_notification`. The `@Godot` macro
    /// overrides this property for them, and subclasses inherit it.
    ///
    /// If you are not using the `@Godot` macro and override `_notification`, also override this to
    /// return `true`, or the override is never called:
    ///
    /// ```
    /// open override class var _overridesNotification: Bool { true }
    /// ```
    open class var _overridesNotification: Bool {
        false
    }

    @inline(never)
    public static func attemptToUseObjectFreedByGodot() {
        fatalError ("Wrapped.handle was nil, which indicates the object was cleared by Godot")
    }

    // The generated GDExtension class hides the C module of the same name in
    // Swift 6.3 interfaces. Use this alias in the generated overrides.
    @_spi(SwiftGodotRuntimePrivate) public typealias VirtualDispatcher = GDExtensionClassCallVirtual

    @_spi(SwiftGodotRuntimePrivate) open class func getVirtualDispatcher(name: StringName, hash: UInt32) -> VirtualDispatcher? {
        pd ("SWARN: getVirtualDispatcher (\"\(name)\", hash: \(hash)) reached Wrapped on class \(self)")
        return nil
    }

    // Override this to add some custom logic to the class initialization of @Godot annotated classes.
    // This function will only be called if the class in question is annotated with @Godot
    public class func initClass() {
    }

    deinit {
        // Use the following to catch the deinit happening and then the free framework
        // code running - we have no way of notifying that code that we are dead.
        #if DEBUG_DEINIT
        let opaque: UnsafeMutableRawPointer = Unmanaged.passUnretained(self).toOpaque()
        print ("Wrapped.deinit \(String(describing: opaque)) handle=\(handle)")
        if let so = self as? Object {
            if so.isValid {
                print ("   -> \(so)")
            } else {
                print("    -> \(type(of:self)) [DIED BEFORE DEINIT]")
            }
        }
        #endif
        if let handle {
            guard extensionInterface.objectShouldDeinit(object: self) else { return }
#if DEBUG_INSTANCES
            let type = xmap[handle] ?? "unknown"
            let txt = "DEINIT for object=\(type) handle=\(handle)"
#endif

            if self is RefCounted {
                // Godot may already have consumed the final native reference before
                // the Swift wrapper is torn down, especially for editor-managed resources.
                if let refCounted = self as? RefCounted, refCounted.getReferenceCount() <= 0 {
		    print("RefCounted: it was already zero, flagging as deinited.");
                    extensionInterface.objectDeinited(object: self)
                    return
                }
                var queued = false
                var late = false
                #if SWIFTGODOT_WITH_MULTI_PROCESS
                let id = extensionInterface.getCurrenDomain()
                #endif
                // The check, the queueing and `callDeferred` all happen under `freeLock`, so shutdown can't stop
                // deferred calls between them (see `setCanDeferRelease`).
                freeLock.withLockVoid {
                    // Late in shutdown Godot deletes its MessageQueue. `callDeferred` after that point
                    // crashes. Releasing it right here also isn't safe because this deinit can run inside
                    // Godot's `unreference`.
                    guard canDeferReleaseLocked() else {
                        late = true
                        return
                    }
                    queued = true
                    #if SWIFTGODOT_WITH_MULTI_PROCESS
                    if pendingReleaseCallables[id] == nil {
                        pendingReleaseCallables[id] = Callable ({ (args: borrowing Arguments) in
                            releasePendingObjects()
                            return nil
                        })
                    }
                    pendingReleaseHandles[id, default: []].append(handle)
                    if pendingReleaseHandles[id]?.count == 1 {
                        pendingReleaseCallables[id]?.callDeferred()
                    }
                    #else
                    if Wrapped.deferred == nil {
                        Wrapped.deferred = Callable ({ (args: borrowing Arguments) in
                            releasePendingObjects()
                            return nil
                        })
                    }
                    pendingReleaseHandles.append(handle)
                    if pendingReleaseHandles.count == 1 {
                        Wrapped.deferred?.callDeferred()
                    }
                    #endif
                }
                guard queued else {
                    // The core deinitialization level releases the reference if that's safe, or leaves it to Godot's
                    // exit-time cleanup.
                    if late, isFrameworkWrapper(type(of: self)) {
                        freeLock.withLockVoid {
                            lateReleases.append(LateRelease(handle: handle, instanceId: instanceId, domainId: domainId))
                        }
                    }
                    extensionInterface.objectDeinited(object: self)
                    return
                }
            }
        }
        extensionInterface.objectDeinited(object: self)
    }
    #if SWIFTGODOT_WITH_MULTI_PROCESS
    static var bindingCallback = GDExtensionInstanceBindingCallbacks(
        create_callback: bindingCreate,
        free_callback: bindingFree,
        reference_callback: bindingReference)
    #else
    static var userTypeBindingCallback = GDExtensionInstanceBindingCallbacks(
        create_callback: userTypeBindingCreate,
        free_callback: userTypeBindingFree,
        reference_callback: userTypeBindingReference)

    static var frameworkTypeBindingCallback = GDExtensionInstanceBindingCallbacks(
        create_callback: frameworkTypeBindingCreate,
        free_callback: frameworkTypeBindingFree,
        reference_callback: frameworkTypeBindingReference)
    #endif

    /// Returns the Godot's class name as a `StringName`, returns the empty string on error
    public var godotClassName: StringName {
        var sc: StringName.ContentType = StringName.zero
        
        if gi.object_get_class_name (handle, extensionInterface.getLibrary(), &sc) != 0 {
            let sn = StringName(takingOver: sc)
            return sn
        }
        return ""
    }

    /// This method is posted by Godot, you can override this method and
    /// be notified of interesting events, the values for this notification are declared on various
    /// different types, like the constants in Object or Node.
    ///
    /// For example `Node.notificationProcess`
    open func _notification(code: Int, reversed: Bool) {
    }

    ///  Called whenever Godot retrieves value of property. Allows to customize existing properties.
    /// Return true if you made changes to the PropInfo value you got
    open func _validateProperty(_ property: inout PropInfo) -> Bool {
        return false
    }
    
    /// Override this if you want to have a property with special handling, perhaps the actual value gets stored elsewhere.
    /// - Parameters:
    ///     - property: The name of the property to set
    ///     - value: A Variant representing the value to be stored.
    /// - Returns:
    /// Return `true` if you've handled the property and stored the value supplied - or discarded it but don't wish for the standard property storage to apply.
    /// Return `false` if you don't have any special handling for the named property. Godot will store it in the usual way.
    open func _set(property: StringName, value: consuming Variant?) -> Bool {
        return false
    }

    /// Override this if you want to have a property with special handling, perhaps the actual value gets stored elsewhere. For properties stored in the
    /// standard way (such as `@Export` properties) there is no need to override default behavior and you should treat those as unhandled.
    /// - Parameters:
    ///     - property: The name of the property to get
    /// - Returns:
    /// Returns the value retieved, or `GetPropertyResult.unhandledProperty` if there is no special handling for this property. Returning
    /// `.unhandledProperty` does not neccesarily mean that the property doesn't exist, and Godot will apply its standard behavior for get() if you return this.
    open func _get(property: StringName) -> GetPropertyResult {
        return .unhandledProperty
    }

    /// Override this method if your object has non-standard properties, such as any that are dynamically created at runtime. The list of properties
    /// returned here is treats as *additional* to any standard properties (including `@Export` properties), and you cannot hide existing properties with this method.
    /// If you return any properties here, you almost certainly need to also override `_get()`, `_set()` to handle your special properties, and should consider overriding
    /// `_propertyGetRevert()` and `_propertyCanRevert()`
    ///  - Returns:
    ///    An array of PropInfos representing all the extra properties your object supports. If any of these properties clash with standard properties, the result is undefined.
    open func _getPropertyList() -> [PropInfo]? {
        return nil
    }
    
    /// Override if you want to allow reverting for the named property. You should also override `_propertyGetRevert()` Note that you do NOT have to return
    /// `true` for any properties that you are not applying special handling to. Standard properties and any `@Export` properties will be handled appropriately even
    /// if you return `false` here.
    ///  - Returns:
	/// `.unhandledProperty` if the method does not recognize the named property or chooses not to act on it. This doesn't imply the property doesn't exist,
    ///                 and it's still possible the revert can happen if another implementation in the chain responds to allow it.
    ///  `.handledProperty` if the method recognizes and handles the named property. The value will be:
    ///   `true` if the named property supports reverting - this will almost always result in a subsequent call to `_propertyGetRevert()`
    ///  `false` if the property does not support reverting.
    open func _propertyCanRevert(property: StringName) -> PropertyCanRevertResult {
		return .unhandledProperty
    }

    /// Override to return the revert value for any special properties in your class. Note that if you do not also override `_propertyCanRevert()`for the same property,
    /// this method will never be called.
    /// - Returns:
    /// If you do not handle the named property, return .unhandledProperty. If it's a standard or `@Export` property, Godot will still revert it so you don't need to worry
    /// about any of those. Otherwise return the revert value as a Variant.
    open func _propertyGetRevert(property: StringName) -> GetPropertyResult {
        return .unhandledProperty
    }

    /// Checks if this object has a script with the given method.
    /// - Parameter method: StringName identifying the method.
    /// - Returns: `true` if the object has a script and that script has a method with the given name.
    /// `false` if the object has no script.
    public func hasScript (method: StringName) -> Bool {
        guard let objectHasScriptMethod = gi.object_has_script_method else {
            fatalError("Godot interface method 'object_has_script_method' was not available at runtime.")
        }
        return objectHasScriptMethod(handle, &method.content) != 0
    }
    
    /// Invokes the specified method on the object
    /// - Parameters:
    ///  - method: the method to invoke on the target
    ///  - arguments: variable list of arguments
    /// - Returns: if there is an error, this function raises an error, otherwise, a Variant with the result is returned
    public func callScript (method: StringName, _ arguments: Variant?...) throws -> Variant? {
        try callScript(method: method, arguments: arguments)
    }

    /// Invokes the specified method on the object, taking its arguments as an array.
    ///
    /// Same as ``callScript(method:_:)``, for callers that already have the arguments in
    /// a collection and so cannot use the variadic form.
    /// - Parameters:
    ///  - method: the method to invoke on the target
    ///  - arguments: the arguments to pass
    /// - Returns: if there is an error, this function raises an error, otherwise, a Variant with the result is returned
    public func callScript (method: StringName, arguments: [Variant?]) throws -> Variant? {
        var args: [UnsafeRawPointer?] = []
        let cptr = UnsafeMutableBufferPointer<Variant.ContentType>.allocate(capacity: arguments.count)
        defer { cptr.deallocate () }
        
        for idx in 0..<arguments.count {
            cptr [idx] = arguments[idx].content
            args.append (cptr.baseAddress! + idx)
        }
        var result = Variant.zero
        var error = GDExtensionCallError()
        guard let objectCallScriptMethod = gi.object_call_script_method else {
            fatalError("Godot interface method 'object_call_script_method' was not available at runtime.")
        }
        objectCallScriptMethod(handle, &method.content, &args, Int64(args.count), &result, &error)
        if error.error != GDEXTENSION_CALL_OK {
            throw toCallErrorType(error.error)
        }
        
        return Variant(takingOver: result)
    }
    
    /// For use by the framework, you should not need to call this.
    public required init(_ context: InitContext) {
        handle = context.handle
        instanceId = extensionInterface.objectInstanceId(for: context.handle)
        domainId = extensionInterface.getCurrenDomain()
        extensionInterface.objectInited(object: self)
        bindSwiftObject(self, context)
        if context.notifyPostinitialize && !(self is RefCounted) {
            _notifyPostinitialize(self)
        }
    }
    
    /// This property indicates if the instance is valid or not.
    ///
    /// In Godot, some objects can be freed manually, and in particular
    /// when you call the ``Node/queueFree()`` which might queue the object
    /// for disposal
    public var isValid: Bool {
        guard let handle else {
            return false
        }
        return extensionInterface.objectIsValid(handle: handle, instanceId: instanceId, domainId: domainId)
    }

    /// Use this to release objects that are neither Nodes or RefCounted subclasses.
    ///
    /// To release a ``Node`` or a Node subclass, call ``Node.queueFree()``,
    /// ``RefCounted`` objects are destroyed automatically when the last reference
    /// is gone, so it is not necessary to call ``free`` on those.
    public func free() {
        // Ask ClassDB rather than Object.is_class: the latter's signature changed in
        // Godot 4.7 (String to StringName), so its 4.7 method bind does not exist on
        // older engines, while is_parent_class has been stable across 4.x.
        if let handle, ClassDB.isParentClass(StringName(objectClassName(handle)), inherits: "Node") {
            print ("SwiftGodot: Cannot call free() on Nodes; queueFree() should be used instead.")
            return
        }
        guard !(self is RefCounted) else  {
            print ("SwiftGodot: Cannot call free() on RefCounted; release all references to it instead.")
            return
        }
        guard isValid else {
            print ("SwiftGodot: free() called on an invalid object.")
            return
        }
        guard extensionInterface.objectShouldDeinit(object: self) else {
            print ("SwiftGodot: free() called with an invalid instance.")
            return
        }

        gi.object_destroy(handle)
    }
    
    open class var godotClassName: StringName {
        fatalError("Subclasses of Wrapped must override godotClassName")
    }
    
    open class var classInitializer: Void { () }

    /// Internal API. Godot class reference XML for this class, generated by the `@Godot` macro
    /// from its documentation comments when SwiftGodot is built with the `with_editor_documentation`
    /// trait and the class's module defines `SWIFTGODOT_INCLUDE_EDITOR_DOCUMENTATION`.
    /// The editor loads it when the class is registered.
    open class var _editorDocumentation: String? { nil }
    
    /// Indicates during which engine initialization stage this class is registered. `.scene` is default. This value is taken into consideration when using `#initSwiftExtension(cdecl:types:)`  or `EntryPointGeneratorPlugin`.
    open class var classInitializationLevel: ExtensionInitializationLevel { .scene }
}

/// We can't simply extend `Wrapped`, because `convenience init` do not keep polymorphic `Self`.
public extension _GodotBridgeable where Self: Wrapped {
    /// Initialize a new object.
    init() {
        guard let constructed = constructNativeObject(className: Self.godotClassName) else {
            fatalError("SWIFT: It was not possible to construct a \(Self.godotClassName.description)")
        }

        self.init(InitContext(
            handle: constructed.handle,
            origin: .swift,
            ownsInitialReference: constructed.ownsInitialReference,
            notifyPostinitialize: false
        ))
        _notifyPostinitialize(self)
    }
    
    /// Delicate API.
    /// Initialize a new object from a raw handle.
    init(nativeHandle: GodotNativeObjectPointer) {
        self.init(InitContext(handle: nativeHandle, origin: .adoptedHandle))
    }
}

/// Finds the reference of a dead wrapper for `handle`, so that a new wrapper can reuse it. Call this with `tableLock` held.
///
/// Godot recorded this reference as its binding, whichever table holds it. The tables can differ because the new
/// wrapper can have a different kind of type: an object of an unregistered Swift subclass is wrapped again as its
/// framework type.
///
/// - Returns: The reference, and whether it belonged to a user type. Nil if there is none, or its wrapper is alive.
private func takeDeadReferenceLocked(
    for handle: GodotNativeObjectPointer,
    frameworkType: Bool
) -> (reference: WrappedReference, wasUserType: Bool)? {
    if let existing = liveSubtypedObjects[handle] {
        // Keep the entry in this table: the recorded callbacks remove it from there.
        return existing.value == nil ? (existing, true) : nil
    }
    guard let existing = liveFrameworkObjects[handle], existing.value == nil else { return nil }
    if !frameworkType {
        // Lookups of user types read only the table of user types.
        liveFrameworkObjects.removeValue(forKey: handle)
        liveSubtypedObjects[handle] = existing
    }
    return (existing, false)
}

#if SWIFTGODOT_WITH_MULTI_PROCESS
func bindSwiftObject(_ object: some Wrapped, _ context: InitContext) {
    let type = Swift.type(of: object)
    let thisTypeName = StringName (stringLiteral: String (describing: type))
    let frameworkType = isFrameworkWrapper(type)

    var callbacks: GDExtensionInstanceBindingCallbacks = Wrapped.bindingCallback

    if let refCounted = object as? RefCounted, refCounted.getReferenceCount() < 1 {
        fatalError ("Attempting to create a RefCounted wrapper to an object that is not referenced")
    }

    // When Swift adopts the initial claimed reference from `classdb_construct_object3`
    // (`ownsInitialReference == true`), `RefCounted.init` skips `initRef()`, so the reference
    // callback will not run to weaken the wrapper. Start weak when Swift holds the only reference
    // so `MyRes()` and `InitContext.createObject` do not leak.
    let initialStrong: Bool
    if context.ownsInitialReference,
       let refCounted = object as? RefCounted,
       refCounted.getReferenceCount() <= 1 {
        initialStrong = false
    } else {
        initialStrong = true
    }

    // Godot can keep objects alive even after our last wrapper has died. When it does, it still has that wrapper's
    // reference as its binding. Therefore, we need to reuse that binding. (see `WrappedReference.rebind`).
    var reboundDeadUserType = false
    let reference: WrappedReference = tableLock.withLock {
        guard let handle = object.handle else {
            return WrappedReference(object, strong: initialStrong)
        }
        // Read the entry directly from the global table. A local copy of the dictionary makes the
        // insert below copy all the storage (copy-on-write).
        if let dead = takeDeadReferenceLocked(for: handle, frameworkType: frameworkType) {
            reboundDeadUserType = dead.wasUserType
            dead.reference.rebind(object, strong: initialStrong)
            return dead.reference
        }
        let reference = WrappedReference(object, strong: initialStrong)
        if frameworkType {
            liveFrameworkObjects[handle] = reference
        } else {
            liveSubtypedObjects[handle] = reference
        }
        return reference
    }

    if reboundDeadUserType {
        print("SwiftGodot: rebinding dead user subclass wrapper \(type) for handle \(context.handle); prior Swift state was lost")
    }

    object.wrapper = reference

    let unmanaged = Unmanaged<WrappedReference>.passUnretained(reference)

    if !frameworkType {
        withUnsafeMutablePointer(to: &thisTypeName.content) { ptr in
            // `freeFunc` releases this retain once. A rebound user type has it already.
            let instance = reboundDeadUserType ? unmanaged : unmanaged.retain()
            gi.object_set_instance(context.handle, ptr, instance.toOpaque())
        }
    }

    if context.origin.constructedHere {
        // `bindingFree` releases this retain.
        gi.object_set_instance_binding(context.handle, extensionInterface.getLibrary(), unmanaged.retain().toOpaque(), &callbacks)
    } else if context.origin == .adoptedHandle {
        // Someone else's object: record the wrapper in this runtime's own binding slot.  The
        // `.godot` origin does not come through here - that wrapper is built inside
        // `bindingCreate`, which the engine is calling from `object_get_instance_binding`, and
        // it records the binding by returning it.
        recordAdoptedInstanceBinding(context.handle, expecting: unmanaged.toOpaque(), &callbacks)
    }
}
#else
func bindSwiftObject(_ instance: some Wrapped, _ context: InitContext) {
    let handle = context.handle
    let type = Swift.type(of: instance)
    let thisTypeName = StringName (stringLiteral: String (describing: type))
    let frameworkType = isFrameworkWrapper(type)
    
    var callbacks: GDExtensionInstanceBindingCallbacks
    if frameworkType {
        callbacks = Wrapped.frameworkTypeBindingCallback
    } else {
        callbacks = Wrapped.userTypeBindingCallback
    }

    let strong: Bool
    if let refCounted = instance as? RefCounted, refCounted.getReferenceCount() <= 1 {
        strong = false
    } else {
        strong = true
    }

    // Godot can keep objects alive even after our last wrapper has died. When it does, it still has that wrapper's
    // reference as its binding. Therefore, we need to reuse that binding. (see `WrappedReference.rebind`).
    var reboundDeadUserType = false
    let reference: WrappedReference = tableLock.withLock {
        // Read the entry directly from the global table. A local copy of the dictionary makes the
        // insert below copy all the storage (copy-on-write).
        if let dead = takeDeadReferenceLocked(for: handle, frameworkType: frameworkType) {
            reboundDeadUserType = dead.wasUserType
            dead.reference.rebind(instance, strong: strong)
            return dead.reference
        }
        let reference = WrappedReference(instance, strong: strong)
        if frameworkType {
            liveFrameworkObjects[handle] = reference
        } else {
            liveSubtypedObjects[handle] = reference
        }
        return reference
    }

    if reboundDeadUserType {
        print("SwiftGodot: rebinding dead user subclass wrapper \(type) for handle \(handle); prior Swift state was lost")
    }
    
    instance.wrapper = reference

    let unmanaged = Unmanaged<WrappedReference>.passUnretained(reference)

    // This I believe should only be set for user subclasses, and not anything else.
    if frameworkType {
        //pd ("Skipping object registration, this is a framework type")
    } else {
        //pd ("Registering instance with Godot")
        // Retain an additional unmanaged reference that will be released once in freeFunc().
        // A rebound user type has it already.
        let instanceData = reboundDeadUserType ? unmanaged : unmanaged.retain()
        withUnsafeMutablePointer(to: &thisTypeName.content) { ptr in
            gi.object_set_instance(handle, ptr, instanceData.toOpaque())
        }
    }

    if context.origin.constructedHere {
        gi.object_set_instance_binding(handle, extensionInterface.getLibrary(), unmanaged.toOpaque(), &callbacks)
    } else {
        // We did not create this object - it surfaced from Godot, or was adopted from a raw
        // handle - so its creating extension may already own the slot `set` writes.  Record the
        // wrapper in this runtime's own slot instead.
        recordAdoptedInstanceBinding(handle, expecting: unmanaged.toOpaque(), &callbacks)
    }
}
#endif

/// Records the wrapper this runtime just built for an object it did not create, as this
/// runtime's instance binding for that object.
///
/// `object_set_instance_binding` is reserved for the extension that creates the object: it
/// writes that extension's slot and refuses a second live write, so a runtime that merely wraps
/// somebody else's object must not call it.  `object_get_instance_binding` is the multi-tenant
/// half of the pair - it keys by extension token and appends - and it materializes a missing
/// binding by calling back into our create callback, which finds the wrapper in the live tables
/// that `bindSwiftObject` has already populated by this point.
///
/// The call is made for the recording side effect.  It hands back the binding this runtime ends
/// up with, which is the wrapper passed in unless this object still carries a binding from a
/// wrapper that died without Godot having destroyed the object yet - the one case where the
/// tables and the engine can disagree, and previously the case where `set` reported
/// `ERR_FAIL_COND` and left the stale binding in place.
func recordAdoptedInstanceBinding(
    _ handle: GodotNativeObjectPointer,
    expecting binding: UnsafeMutableRawPointer,
    _ callbacks: inout GDExtensionInstanceBindingCallbacks
) {
    let recorded = gi.object_get_instance_binding(handle, extensionInterface.getLibrary(), &callbacks)
    if recorded != binding {
        print("SWIFT ERROR: an older binding for \(handle) is still registered, so this wrapper will not be told when Godot destroys the object")
    }
}

/// The `WrappedReference` this runtime holds for a native object, if it has one.
///
/// Unlike ``existingSwiftObject(for:)`` this does not require the wrapper itself to still be
/// alive: the reference is what a binding records, and it outlives a weakified wrapper.
func liveWrappedReference(for nativeHandle: GodotNativeObjectPointer) -> WrappedReference? {
    tableLock.withLock {
        liveFrameworkObjects[nativeHandle] ?? liveSubtypedObjects[nativeHandle]
    }
}

var userTypes: [String: Object.Type] = [:]

@_spi(SwiftGodotRuntimePrivate) public
var duplicateClassNameDetected: (_ name: StringName, _ type: Object.Type) -> Void = { name, type in
    GD.printErr(
        "Godot already has a class named \(name); skipping registration of \(type). Rename the class or remove the other extension."
    )
}

private func isClassRegistered(_ name: StringName) -> Bool {
    // Only Godot 4.5 and 4.6 need the tag lookup. They lack ClassDB at the core level.
    if let getClassTag = gi.classdb_get_class_tag {
        return getClassTag(&name.content) != nil
    }
    return ClassDB.classExists(class: name)
}

@_spi(SwiftGodotRuntimePrivate) public
func register<T: Object>(type name: StringName, parent: StringName, type: T.Type) {
    if isClassRegistered(name) {
        duplicateClassNameDetected(name, type)
        // Godot rejects the class, so initializing its @Callable methods and properties would
        // send registrations for a class this extension does not own. Do not record it as ours.
        return
    }

    func getVirtual2(_ userData: UnsafeMutableRawPointer?, _ name: GDExtensionConstStringNamePtr?, _ hash: UInt32) -> GDExtensionClassCallVirtual? {
        let typeAny = Unmanaged<AnyObject>.fromOpaque(userData!).takeUnretainedValue()
        guard let type = typeAny as? Object.Type else {
            pd ("The wrapped value did not contain a type: \(typeAny)")
            return nil
        }
        return type.getVirtualDispatcher(name: StringName (fromPtr: name), hash: hash)
    }

    // `type`, not `T.self`: when registration is driven from an array of metatypes - as
    // `#initSwiftExtension(types:)` and the entry-point generator do - `T` binds to the array's
    // static element type, so `T.self` would record every class as `Object`.
    userTypes[name.description] = type

    let retained = Unmanaged<AnyObject>.passRetained(type as AnyObject)
    let classUserData = retained.toOpaque()
    let library = extensionInterface.getLibrary()
    var nameContent = name.content

    switch gi.classdb_register_extension_class {
    case .v6(let registerFn):
        var info = GDExtensionClassCreationInfo6()
        info.create_instance_func = createFunc3(_:_:)
        info.free_instance_func = freeFunc(_:_:)
        info.get_virtual_func = getVirtual2
        if type._overridesNotification {
            info.notification_func = notificationFunc
        }
        info.recreate_instance_func = recreateFunc
        info.validate_property_func = validatePropertyFunc
        info.get_property_list_func = propertyListFunc
        info.free_property_list_func = propertyListFreeFunc2
        info.set_func = setFunc
        info.get_func = getFunc
        info.property_can_revert_func = canRevertFunc
        info.property_get_revert_func = getRevertFunc
        info.is_exposed = 1
        info.class_userdata = classUserData
        registerFn(library, &nameContent, &parent.content, &info)
    case .v5(let registerFn):
        var info = GDExtensionClassCreationInfo5()
        info.create_instance_func = createFunc2(_:_:)
        info.free_instance_func = freeFunc(_:_:)
        info.get_virtual_func = getVirtual2
        if type._overridesNotification {
            info.notification_func = notificationFunc
        }
        info.recreate_instance_func = recreateFunc
        info.validate_property_func = validatePropertyFunc
        info.get_property_list_func = propertyListFunc
        info.free_property_list_func = propertyListFreeFunc2
        info.set_func = setFunc
        info.get_func = getFunc
        info.property_can_revert_func = canRevertFunc
        info.property_get_revert_func = getRevertFunc
        info.is_exposed = 1
        info.class_userdata = classUserData
        registerFn(library, &nameContent, &parent.content, &info)
    }
    // These conversions call Godot, so do them before taking the lock.
    let className = name.description
    let parentName = parent.description
    registrationLock.withLockVoid {
        registeredClasses.append(RegisteredClass(
            name: className,
            parent: parentName,
            library: library,
            level: registrationLevels[OpaquePointer(library)] ?? .core
        ))
    }
    EditorInterop.loadClassDocumentation(name: name.description, type: type)
    if var extensionInterface {
        if extensionInterface.classDBReady {
            _ = type.classInitializer
        } else {
            extensionInterface.pendingInitializers.append({ _ = type.classInitializer })
        }
    }
}

@_spi(SwiftGodotRuntimePrivate) public final class WrappedReference {
    public init(_ val: Wrapped, strong: Bool = true) {
        self.ref = val
        self.domainId = val.domainId
        if strong {
            _ = strongify()
        }
    }
    
    deinit {
        _ = weakify()
    }

    @discardableResult
    public final func strongify() -> Self {
        lock.withLockVoid {
            guard !strong else { return }
            if let ref {
                _ = Unmanaged<Wrapped>.passUnretained(ref).retain()
            }
            strong = true
        }
        return self
    }

    @discardableResult
    public final func weakify() -> Self {
        // Release after the lock: this can be the last reference, and then the wrapper's `deinit` runs.
        let released: Wrapped? = lock.withLock {
            guard strong else { return nil }
            strong = false
            return ref
        }
        if let released {
            Unmanaged<Wrapped>.passUnretained(released).release()
        }
        return self
    }
    
    public final func isStrong() -> Bool {
        lock.withLock { strong }
    }

    /// Points this reference at a new wrapper for the same native object.
    ///
    /// Godot keeps a reference's address as the object's instance binding until it destroys the
    /// object, so a new wrapper for an object Godot kept alive must reuse the reference rather than
    /// replace it. If we were to replace it like normal, then the reference we replaced would get unexpectedly freed
	/// in the binding callbacks leading to a crash.
    ///
    /// - Parameters:
    ///   - val: The new wrapper.
    ///   - strong: Whether the reference keeps the wrapper alive.
    public final func rebind(_ val: Wrapped, strong: Bool) {
        weakify()
        lock.withLockVoid { ref = val }
        if strong {
            strongify()
        }
    }
    
    public var value: Wrapped? {
        lock.withLock { ref }
    }

    /// Protects `ref` and `strong`. Threads that use the same object can change them at the same time, and an
    /// unbalanced change releases the wrapper twice.
    private let lock = NIOLock()
    /// The domain of the native object. Unlike the wrapper's own copy, this stays available after the wrapper dies.
    fileprivate let domainId: UInt8
    private weak var ref: Wrapped?
    private var strong: Bool = false
}

/// Registers the user-type specified with the Godot system, and allows it to
/// receive any of the calls from Godot virtual methods (those that are prefixed
/// with an underscore)
public func register<T: Object>(type: T.Type) {
    guard let superType = Swift._getSuperclass (type) else {
        print ("You can not register the root class")
        return
    }
    let typeStr = String (describing: type)
    let superStr = String(describing: superType)
    register (type: StringName (typeStr), parent: StringName (superStr), type: type)
}

/// Register the enumeration, the enumeration must be nested into a type
public func registerEnum<T>(_ type: T.Type)
where T: RawRepresentable & CaseIterable, T.RawValue == Int64 {
    let fullname = String(reflecting: type)
    let split = fullname.split(separator: ".")
    if split.count != 3 {
        GD.print("Could not register enum \(fullname) it needs 3 components")
        return
    }

    var className = StringName(split[1])
    var enumName  = StringName(split[2])

    withUnsafePointer(to: &className.content) { classPtr in
        withUnsafePointer(to: &enumName.content) { enumPtr in
            for v in type.allCases {
                let keyString = String(describing: v)          // e.g. "foo", "bar"
                var key   = StringName(keyString)
                let value = v.rawValue                         // Int64

                withUnsafePointer(to: &key.content) { keyPtr in
                    gi.classdb_register_extension_class_integer_constant(
                        extensionInterface.getLibrary(),
                        classPtr,
                        enumPtr,
                        keyPtr,
                        value,
                        0)
                }
            }
        }
    }
}

/// Register the enumeration, the enumeration must be nested into a type
public func registerEnum<T>(_ type: T.Type)
where T: RawRepresentable & CaseIterable, T.RawValue == Int {
    let fullname = String(reflecting: type)
    let split = fullname.split(separator: ".")
    if split.count != 3 {
        GD.print("Could not register enum \(fullname) it needs 3 components")
        return
    }

    var className = StringName(split[1])
    var enumName  = StringName(split[2])

    withUnsafePointer(to: &className.content) { classPtr in
        withUnsafePointer(to: &enumName.content) { enumPtr in
            for v in type.allCases {
                let keyString = String(describing: v)          // e.g. "foo", "bar"
                var key   = StringName(keyString)
                let value = v.rawValue                         // Int64

                withUnsafePointer(to: &key.content) { keyPtr in
                    gi.classdb_register_extension_class_integer_constant(
                        extensionInterface.getLibrary(),
                        classPtr,
                        enumPtr,
                        keyPtr,
                        Int64(value),
                        0)
                }
            }
        }
    }
}

/// Internal API. Emitted by the `@Godot` macro for every nested enum declaration.
///
/// When the enum is `CaseIterable` and `RawRepresentable` with a `BinaryInteger`
/// raw value, its cases are registered with Godot as integer constants grouped
/// under the enum's name. The disfavored overload below makes this a no-op for
/// any enum that does not satisfy those constraints, so the macro can emit an
/// unconditional call without inspecting the enum's conformances.
public func _registerEnumIfPossible<T>(_ type: T.Type)
where T: RawRepresentable & CaseIterable, T.RawValue: BinaryInteger {
    let fullname = String(reflecting: type)
    let split = fullname.split(separator: ".")
    if split.count != 3 {
        GD.print("Could not register enum \(fullname) it needs 3 components")
        return
    }

    var className = StringName(split[1])
    var enumName  = StringName(split[2])

    withUnsafePointer(to: &className.content) { classPtr in
        withUnsafePointer(to: &enumName.content) { enumPtr in
            for v in type.allCases {
                let keyString = String(describing: v)          // e.g. "foo", "bar"
                var key   = StringName(keyString)
                let value = Int64(v.rawValue)

                withUnsafePointer(to: &key.content) { keyPtr in
                    gi.classdb_register_extension_class_integer_constant(
                        extensionInterface.getLibrary(),
                        classPtr,
                        enumPtr,
                        keyPtr,
                        value,
                        0)
                }
            }
        }
    }
}

/// Internal API. No-op fallback for enums that are not `CaseIterable` &
/// `RawRepresentable` with a `BinaryInteger` raw value. See the constrained
/// overload above.
@_disfavoredOverload
public func _registerEnumIfPossible<T>(_ type: T.Type) {
    // Nothing to register: the enum cannot be mapped to Godot integer constants.
}

/// Unregisters a class that was registered with `register(type:)`.
///
/// Some classes can't be unregistered safely when the extension is being deinitialized.
/// SwiftGodot unregisters it as soon as it can, either after the deinitialization hook has run, or at a later level.
///
/// - Parameters:
///   - type: The class to unregister.
public func unregister<T: Object>(type: T.Type) {
    unregisterClass(named: String(describing: type))
}

private func unregisterClass(named typeStr: String) {
    let library = extensionInterface.getLibrary()
    let (isOwn, isKnown) = registrationLock.withLock {
        (registeredClasses.contains { $0.name == typeStr && $0.library == library },
         registeredClasses.contains { $0.name == typeStr })
    }
    if !isOwn, isKnown {
        // Another extension has the class. This one's registration was skipped as a duplicate.
        return
    }
    let phase = currentDeinitializationPhase()
    if isOwn, phase != .none, mustStayRegistered(typeStr, library: library, phase: phase) {
        pd ("Not unregistering \(typeStr) yet")
        return
    }
    let name = StringName (typeStr)
    pd ("Unregistering \(typeStr)")
    // Godot can refuse removal while subclasses are registered. Keep the methods
    // alive until Godot removes the class.
    let wasRegistered = isClassRegistered(name)
    gi.classdb_unregister_extension_class(library, &name.content)
    if wasRegistered && !isClassRegistered(name) {
        registrationLock.withLockVoid {
            registeredClasses.removeAll { $0.name == typeStr && $0.library == library }
        }
        EditorInterop.forgetClassDocumentation(name: typeStr)
        MethodOwner(library: library, className: name.content).releaseMethods()
    }
}

/// Determines whether unregistering a class now would fail or leave objects with a dangling class.
///
/// Godot refuses to unregister a class that still has subclasses. It will unregister one that still has instances,
/// but it frees the class data those instances point to, so using or releasing them afterwards reads freed memory.
///
/// - Parameters:
///   - name: The name of the class.
///   - library: The token of the extension that registered it.
///   - phase: What the current domain's extension is being deinitialized for.
/// - Returns: True if the class has registered subclasses or, when the engine is shutting down, instances.
private func mustStayRegistered(
    _ name: String,
    library: UnsafeMutableRawPointer,
    phase: DeinitializationPhase
) -> Bool {
    let hasSubclasses = registrationLock.withLock {
        registeredClasses.contains { $0.parent == name && $0.library == library }
    }
    if hasSubclasses {
        return true
    }

    // Unregistering a class drops its cached property defaults, and the deinitialization hook can drop objects too.
    // Their releases are queued. Do them now, while the classes of those objects are still registered. This is also
    // necessary when the engine keeps running: its next MessageQueue flush comes after the classes are gone.
    releasePendingObjectsUntilEmpty()

    // An extension that's unloaded or reloaded while the engine keeps running has to give up all its classes.
    guard phase == .shuttingDown else { return false }

    // Look only at objects of this domain. Another engine in this process can free its objects at any time, and its
    // objects can't be instances of this engine's classes.
    let domain = extensionInterface.getCurrenDomain()
    let handles = tableLock.withLock {
        liveSubtypedObjects.compactMap { handle, reference in reference.domainId == domain ? handle : nil }
    }
    let className = StringName(name)
    return handles.contains { handle in
        // Ask Godot, as the Swift wrapper of an object that Godot holds can be gone already.
        let objectClass = StringName()
        return gi.object_get_class_name(handle, library, &objectClass.content) != 0 && objectClass == className
    }
}

/// What SwiftGodot is deinitializing an extension for.
enum DeinitializationPhase {
    /// No extension is being deinitialized.
    case none
    /// The extension is being unloaded or reloaded, and the engine keeps running.
    case unloading
    /// The engine is shutting down.
    case shuttingDown
}

/// Protects the registration state below, because engines in the same process can use it from different threads.
/// Do not call Godot while you hold it: Godot can call back into code that takes it again.
private let registrationLock = NIOLock()

/// The phase of each domain that has one other than `.none`. Use only under `registrationLock`.
private var deinitializationPhases: [UInt8: DeinitializationPhase] = [:]

/// The current domain's phase.
private func currentDeinitializationPhase() -> DeinitializationPhase {
    let domain = extensionInterface.getCurrenDomain()
    return registrationLock.withLock { deinitializationPhases[domain] ?? .none }
}

/// Sets the current domain's phase. It is not `.none` while an extension's deinitialization hook runs and its
/// remaining classes are unregistered.
func setDeinitializationPhase(_ phase: DeinitializationPhase) {
    let domain = extensionInterface.getCurrenDomain()
    registrationLock.withLockVoid { deinitializationPhases[domain] = phase == .none ? nil : phase }
}

/// A class registered through `register(type:)`
private struct RegisteredClass {
    let name: String
    let parent: String
    /// The token of the extension that registered it.
    let library: UnsafeMutableRawPointer
    /// The initialization level whose deinitialization unregisters the class.
    let level: ExtensionInitializationLevel
}

/// Classes registered through `register(type:)`, oldest first. Godot requires that subclasses
/// be unregistered before their parents, so keeping this in order allows us to fulfill that contract.
/// Use only under `registrationLock`.
private var registeredClasses: [RegisteredClass] = []

/// The level that a class registered now belongs to, for each extension. Keyed by its library token.
///
/// This is the level being initialized or, after initialization, the last one reached, but at most `.scene`.
/// Use only under `registrationLock`.
private var registrationLevels: [OpaquePointer: ExtensionInitializationLevel] = [:]

/// Sets the level that the extension's next classes belong to, or forgets the extension if `level` is nil.
func setRegistrationLevel(_ level: ExtensionInitializationLevel?, library: UnsafeMutableRawPointer) {
    registrationLock.withLockVoid { registrationLevels[OpaquePointer(library)] = level }
}

/// Unregisters an extension's remaining classes from `level` or above.
///
/// Extensions that call `register(type:)` manually (not using our macro) rarely unregister their classes, and Godot 4.8
/// warns at exit about every class still registered. The `#initSwiftExtension` macro's hook has unregistered most of its
/// classes by the time this runs. That leaves the ones registered manually, and the ones that `unregister(type:)` had
/// to leave registered.
///
/// A class that still has instances when the engine shuts down is left for the next level. If it has some even at
/// `.core`, it stays registered: Godot's warning at exit is better than a crash.
///
/// - Parameters:
///   - library: The token of the extension being deinitialized.
///   - level: The level being deinitialized.
func unregisterRemainingClasses(library: UnsafeMutableRawPointer, level: ExtensionInitializationLevel) {
    let remaining = registrationLock.withLock {
        registeredClasses.filter { $0.library == library && $0.level.rawValue >= level.rawValue }
    }
    for registered in remaining.reversed() {
        unregisterClass(named: registered.name)
    }
    if level == .core {
        // Godot frees the extension next, and can use its address for another one.
        registrationLock.withLockVoid { registeredClasses.removeAll { $0.library == library } }
    }
}

/// Currently contains all instantiated objects, but might want to separate those
/// (or find a way of easily telling appart) framework objects from user subtypes
var liveFrameworkObjects: [GodotNativeObjectPointer: WrappedReference] = [:]
var liveSubtypedObjects: [GodotNativeObjectPointer: WrappedReference] = [:]

public func printSwiftGodotStats() {
    print("User types: \(userTypes.count)")
    print("Framework: \(liveFrameworkObjects.count)")
    print("LiveSubTyped: \(liveSubtypedObjects.count)")

}

// Lock for accessing the above
var tableLock = NIOLock()

// Lock for the pending free list
var freeLock = NIOLock()

#if SWIFTGODOT_WITH_MULTI_PROCESS
/// The domains whose engine is about to delete its MessageQueue. Use only under `freeLock`.
private var deferredReleaseStoppedDomains: Set<UInt8> = []
#else
/// Whether the engine is about to delete its MessageQueue. Use only under `freeLock`.
private var deferredReleaseStopped = false
#endif

/// Whether the current domain's engine still accepts `callDeferred`. Call this with `freeLock` held, and make the
/// deferred call before you release the lock.
func canDeferReleaseLocked() -> Bool {
    #if SWIFTGODOT_WITH_MULTI_PROCESS
    !deferredReleaseStoppedDomains.contains(extensionInterface.getCurrenDomain())
    #else
    !deferredReleaseStopped
    #endif
}

/// Sets whether the current domain's engine accepts `callDeferred`.
///
/// A caller that finds the value true under `freeLock` makes its deferred call before it releases the lock. Thus
/// no deferred call starts after this function returns false.
///
/// - Parameters:
///   - value: False when the engine is about to delete its MessageQueue, true when an engine starts.
func setCanDeferRelease(_ value: Bool) {
    freeLock.withLockVoid {
        #if SWIFTGODOT_WITH_MULTI_PROCESS
        let id = extensionInterface.getCurrenDomain()
        if value {
            deferredReleaseStoppedDomains.remove(id)
        } else {
            deferredReleaseStoppedDomains.insert(id)
        }
        #else
        deferredReleaseStopped = !value
        #endif
    }
}

/// A reference that a wrapper couldn't release when it deinitialized, after deferred calls stopped.
struct LateRelease {
    let handle: GodotNativeObjectPointer
    /// Tells whether `handle` still names the same object.
    let instanceId: GDObjectInstanceID
    let domainId: UInt8
}

/// The references that `releaseLateReferences` releases at the core deinitialization level. Use only under `freeLock`.
var lateReleases: [LateRelease] = []

/// The classes whose objects Godot can destroy at the core deinitialization level (see `canDestroyLate`).
///
/// Godot singletons that it deletes after the servers deinitialization level hold these: `InputMap` holds input events
/// (and through `InputEventShortcut`, shortcuts), and `TranslationServer` holds translations.
private let lateReleasableClasses = ["InputEvent", "Shortcut", "Translation"]

/// Determines whether Godot can destroy an object at the core deinitialization level.
///
/// At that level Godot has deleted its servers (`RenderingServer`, `TextServerManager`) and its script languages. 
/// Destructors that use them crash therefore crash. Thus the object must be of a class in `lateReleasableClasses`, not of an extension
/// class, and have no script. Godot 4.8 removes GDScripts from all objects before that, but earlier versions don't.
/// The same applies to all objects it holds, because Godot can destroy them with it.
///
/// This doesn't make Swift wrappers for the objects it looks at, because each wrapper would add a reference.
///
/// - Parameters:
///   - handle: The object to examine.
///   - visited: The objects examined before this one. A shortcut can hold itself through its events.
/// - Returns: True if the object and all objects it holds can be destroyed.
private func canDestroyLate(_ handle: GodotNativeObjectPointer, visited: inout Set<GodotNativeObjectPointer>) -> Bool {
    guard visited.insert(handle).inserted else { return true }
    guard lateReleasableClasses.contains(where: { objectIsClass(handle, StringName($0)) }) else { return false }

    let className = StringName()
    guard gi.object_get_class_name(handle, extensionInterface.getLibrary(), &className.content) != 0,
          ClassDB.classGetApiType(class: className) == .core else { return false }

    var script = Variant.zero
    gi.object_method_bind_ptrcall(Object.method_get_script, handle, nil, &script)
    guard Variant(takingOver: script) == nil else { return false }

    // `Variant.getNamed` reads the properties below. Without a script or an extension class, it runs no user code.
    var content = Variant.zero
    var payload: GodotNativeObjectPointer? = handle
    Object.variantFromSelf(&content, &payload)
    guard let object = Variant(takingOver: content) else { return false }

    var properties: [StringName] = []
    if objectIsClass(handle, "InputEventShortcut") {
        properties.append("shortcut")
    } else if objectIsClass(handle, "Shortcut") {
        properties.append("events")
    }
    // The editor keeps the original events of a shortcut in its metadata.
    var metaList: Int64 = 0
    gi.object_method_bind_ptrcall(Object.method_get_meta_list, handle, nil, &metaList)
    for name in TypedArray<StringName>(takingOver: metaList) {
        properties.append(StringName("metadata/\(name)"))
    }
    for property in properties {
        guard case .success(let value) = object.getNamed(key: property),
              canDestroyLate(value, visited: &visited) else { return false }
    }
    return true
}

/// Determines whether Godot can destroy the objects in a value at the core deinitialization level.
///
/// - Parameters:
///   - value: The value to examine.
///   - visited: The objects examined before.
/// - Returns: True if the value holds no objects, or only ones that can be destroyed.
private func canDestroyLate(_ value: Variant?, visited: inout Set<GodotNativeObjectPointer>) -> Bool {
    guard let value else { return true }
    switch value.gtype {
    case .object:
        var handle: GodotNativeObjectPointer? = nil
        value.constructType(into: &handle, constructor: Object.selfFromVariant)
        guard let handle else { return true }
        return canDestroyLate(handle, visited: &visited)
    case .array:
        // An array typed with a script class holds the script, which doesn't qualify.
        guard let array = VariantArray(value),
              canDestroyLate(array.getTypedScript(), visited: &visited) else { return false }
        for element in array {
            guard canDestroyLate(element, visited: &visited) else { return false }
        }
        return true
    case .dictionary, .callable:
        // These can hold scripts in ways that this doesn't examine, such as a lambda's.
        return false
    default:
        return true
    }
}

#if SWIFTGODOT_WITH_MULTI_PROCESS
var pendingReleaseHandles: [UInt8: [GodotNativeObjectPointer]] = [:]
var pendingReleaseCallables: [UInt8: Callable] = [:]
#else
var pendingReleaseHandles: [GodotNativeObjectPointer] = []
#endif

private func objectClassName(_ handle: GodotNativeObjectPointer) -> String {
    var sc: StringName.ContentType = StringName.zero
    if gi.object_get_class_name(handle, extensionInterface.getLibrary(), &sc) != 0 {
        return String(StringName(content: sc))
    }
    var result = GString()
    gi.object_method_bind_ptrcall(Object.method_get_class, handle, nil, &result.content)
    return result.description
}

private func currentRefCount(_ handle: GodotNativeObjectPointer) -> Int32? {
    let objectClass = objectClassName(handle)
    var className = FastStringName(objectClass)
    var methodName = FastStringName("get_reference_count")
    guard let bind = withUnsafePointer(to: &className.content, { classPtr in
        withUnsafePointer(to: &methodName.content) { methodPtr in
            gi.classdb_get_method_bind(classPtr, methodPtr, 3905245786)
        }
    }) else {
        return nil
    }
    var result: Int32 = 0
    gi.object_method_bind_ptrcall(bind, handle, nil, &result)
    return result
}

@inline(__always)
private func isTrackedHandle(_ handle: GodotNativeObjectPointer) -> Bool {
    tableLock.withLock {
        liveFrameworkObjects[handle] != nil || liveSubtypedObjects[handle] != nil
    }
}

@inline(__always)
private func removePendingReleaseHandle(_ handle: GodotNativeObjectPointer) {
    freeLock.withLockVoid {
        #if SWIFTGODOT_WITH_MULTI_PROCESS
        for key in pendingReleaseHandles.keys {
            pendingReleaseHandles[key]?.removeAll { $0 == handle }
            if pendingReleaseHandles[key]?.isEmpty == true {
                pendingReleaseHandles.removeValue(forKey: key)
            }
        }
        #else
        pendingReleaseHandles.removeAll { $0 == handle }
        #endif
    }
}

/// How many deferred releases wait for `handle`.
private func pendingReleaseCount(for handle: GodotNativeObjectPointer) -> Int {
    freeLock.withLock {
        #if SWIFTGODOT_WITH_MULTI_PROCESS
        pendingReleaseHandles.values.reduce(0) { total, handles in total + handles.count { $0 == handle } }
        #else
        pendingReleaseHandles.count { $0 == handle }
        #endif
    }
}

/// Use this function to force the disposing of any objects that were queued for destruction
/// this is called automatically by Godot's main loop iteration, but it is expose for the sake
/// of the test suite that wants to release objects without waiting for Godot to run the queue
public func releasePendingObjects() {
    var copy: [GodotNativeObjectPointer] = []

    freeLock.withLock {
        #if SWIFTGODOT_WITH_MULTI_PROCESS
        let id = extensionInterface.getCurrenDomain()
        copy = pendingReleaseHandles[id] ?? []
        pendingReleaseHandles.removeValue(forKey: id)
        #else
        copy = pendingReleaseHandles
        pendingReleaseHandles = []
        #endif
    }
    for handle in copy {
        // During shutdown, Godot may destroy RefCounted objects before the deferred
        // queue is flushed; if so, our instance binding free callbacks will remove
        // the handle from the live tables. In that case, don't call back into Godot
        // with a stale pointer.
        guard isTrackedHandle(handle) else { continue }

#if DEBUG
	// Expensive, calls currentRefCount.
	// Editor-managed RefCounted objects can reach zero before the deferred flush runs.
        if let refCount = currentRefCount(handle), refCount <= 0 {
	    fatalError("We had a zero refCount handle here, this should not happen")
        }
#endif

        var result: Bool = false
        gi.object_method_bind_ptrcall(RefCounted.method_unreference, handle, nil, &result)
        if result {
            gi.object_destroy(handle)
        }
    }
}

/// Releases queued objects until none are left, including any queued by the releases themselves.
func releasePendingObjectsUntilEmpty() {
    while true {
        let empty = freeLock.withLock {
            #if SWIFTGODOT_WITH_MULTI_PROCESS
            (pendingReleaseHandles[extensionInterface.getCurrenDomain()] ?? []).isEmpty
            #else
            pendingReleaseHandles.isEmpty
            #endif
        }
        if empty { return }
        releasePendingObjects()
    }
}

/// Releases the references in `lateReleases` that belong to the current domain, if Godot can destroy their objects now.
///
/// A release can make Godot drop its last reference to another object whose wrapper then adds its own reference to
/// the list. Thus this releases until no references are left.
func releaseLateReferences() {
    let domain = extensionInterface.getCurrenDomain()
    while true {
        let batch: [LateRelease] = freeLock.withLock {
            let batch = lateReleases.filter { $0.domainId == domain }
            lateReleases.removeAll { $0.domainId == domain }
            return batch
        }
        if batch.isEmpty { return }
        // An earlier release may have freed an object, and another may since have taken its address.
        for entry in batch where extensionInterface.objectIsValid(handle: entry.handle, instanceId: entry.instanceId,
                                                                    domainId: entry.domainId) {
            var visited: Set<GodotNativeObjectPointer> = []
            guard canDestroyLate(entry.handle, visited: &visited) else { continue }
            var result: Bool = false
            gi.object_method_bind_ptrcall(RefCounted.method_unreference, entry.handle, nil, &result)
            if result {
                gi.object_destroy(entry.handle)
            }
        }
    }
}

/// Clears deferred releases that belong to `id` during extension shutdown.
public func clearPendingReleaseState(forDomain id: UInt8) {
    freeLock.withLockVoid {
        lateReleases.removeAll { $0.domainId == id }
        #if SWIFTGODOT_WITH_MULTI_PROCESS
        pendingReleaseHandles.removeValue(forKey: id)
        pendingReleaseCallables.removeValue(forKey: id)
        #else
        pendingReleaseHandles.removeAll()
        Wrapped.deferred = nil
        #endif
    }
}
 
 ///
 /// Looks into the liveSubtypedObjects table if we have an object registered for it,

///
/// Looks into the liveSubtypedObjects table if we have an object registered for it,
/// and if we do, we returned that existing instance.
///
/// The idioms is that we only need to look up subtyped objects, because those
/// are the only ones that would keep state
func lookupLiveObject (handleAddress: GodotNativeObjectPointer) -> Wrapped? {
    tableLock.withLock {
        return liveSubtypedObjects [handleAddress]?.value
    }
}

///
/// Looks into the liveSubtypedObjects table if we have an object registered for it,
/// and if we do, we returned that existing instance.
///
/// We are surfacing this, so that when we recreate an object resurfaced in a collection
/// we do not get the base type, but the most derived one
func lookupFrameworkObject (handleAddress: GodotNativeObjectPointer) -> Wrapped? {
    tableLock.withLock {
        return liveFrameworkObjects [handleAddress]?.value
    }
}

func existingSwiftObject(for nativeHandle: GodotNativeObjectPointer) -> Wrapped? {
    tableLock.withLock {
        if let o = (liveFrameworkObjects [nativeHandle]?.value ?? liveSubtypedObjects [nativeHandle]?.value) {
            return o
        }
        
        return nil
    }
}

/// Return value for methods which may or may not return a value for a named property
public enum GetPropertyResult: ~Copyable {
	/// The method doesn't recognize or chooses not to operate on the named property. This does not neccesarily mean the property doesn't exist.
	case unhandledProperty
	/// The method handled the named property and has returned a value corresponding to it.
	case variant(FastVariant?)
	
	/// Convenience function for constructing a `GetPropertyResult` from any VariantConvertible value
	static public func from(_ value: some VariantConvertible) -> Self {
		.variant(value.toFastVariant())
	}
}

/// Return value for methods which may or may not return a value for a named property
public enum PropertyCanRevertResult: ~Copyable {
	/// The method doesn't recognize or chooses not to operate on the named property. This does not neccesarily mean the property doesn't exist.
	case unhandledProperty
	/// The method recognizes the property in question and is providing an answer as to whether revert is allowed.
	case handledProperty(canRevert: Bool)
}


/// Describes the lifetime contract of an object pointer surfaced to Swift.
///
/// This enum is about refcount behavior, not construction context.
/// It determines what is the native ownership for the pointer.
///
/// Use this when reconciling Swift wrapper identity with Godot native lifetime.
/// Do not use it to distinguish whether the wrapper was initialized from Swift,
/// from Godot, or from a GDScript-created user type. That is handled by
/// ``InitOrigin``.
public enum ReturnedObjectOwnership {
    /// The object pointer is borrowed, so a new Swift wrapper must retain its own native ref.
    case borrowed

    /// Godot returned an owned `Ref<T>` wrapper that SwiftGodot should consume.
    case refWrapper

    /// Godot returned an object pointer directly from the API return slot.
    ///
    /// When the static type is `RefCounted`, the slot holds one owned reference for Swift to adopt.
    /// For any other static type the slot is a raw pointer without a reference, so a new wrapper
    /// for a `RefCounted` object must take its own.
    case godotApiReturn
}

// The following function makes the reference count of RefCounted objects consistent
// with the semantics of the source that surfaced them to Swift:
// - borrowed: Swift must acquire a native reference when creating the first wrapper.
// - refWrapper: Godot returned an owned Ref<> wrapper that Swift must consume.
// - godotApiReturn: Godot returned the object through a standard API return slot.
//   For a Ref<> return, a new wrapper adopts that reference and an existing wrapper releases it.
//   A plain Object return holds no reference, so a new wrapper must acquire one.
//   A user-subclass Resource leaves ResourceCache when its wrapper dies, so a reload
//   before the deferred flush does not reuse a native handle whose Swift state is gone.
func handleReturnedObject<T: Wrapped>(
    staticType: T.Type,
    object: Wrapped?,
    ownership: ReturnedObjectOwnership,
    isExistingWrapper: Bool
) {
    switch ownership {
    case .godotApiReturn:
        // A `Ref<T>` return slot holds one owned reference for each call.
        // A new wrapper adopts that reference.
        // An existing wrapper has its own reference, so release the extra one.
        guard staticType is RefCounted.Type else {
            // A plain `Object` return slot is a raw pointer and holds no reference, so a new
            // wrapper for a RefCounted object must take its own.
            if !isExistingWrapper, let refCounted = object as? RefCounted {
                refCounted.reference()
            }
            return
        }
        guard isExistingWrapper else { return }
        guard let refCounted = object as? RefCounted else {
            return
        }
        refCounted.unreference()

    case .borrowed:
        if !isExistingWrapper, let refCounted = object as? RefCounted {
            refCounted.reference()
        }

    case .refWrapper:
        guard let refCounted = object as? RefCounted else { return }

        if staticType is RefCounted.Type {
            refCounted.unreference()
        } else if !isExistingWrapper {
            refCounted.reference()
        }
    }
}

/// Get an existing Swift object which is bound to Godot `nativeHandle` or initialize a new one and bind it
// @_spi(SwiftGodotRuntimePrivate)
/// The name this module was compiled under: "SwiftGodotRuntime", or an alias
/// such as "XogotSwiftGodotRuntime" when the package is vendored with renamed
/// modules (see the switches in Package.swift).
let runtimeModuleName = String(reflecting: Wrapped.self).split(separator: ".", maxSplits: 1).first.map(String.init) ?? "SwiftGodotRuntime"

/// The name of the API module that sits on top of this one. That module cannot
/// be referenced from here, so its name is derived from ours: by construction
/// (Package.swift) it is this module's name without the "Runtime" suffix.
private let godotModuleName = runtimeModuleName.hasSuffix("Runtime")
    ? String(runtimeModuleName.dropLast("Runtime".count))
    : runtimeModuleName

let SwiftGodot_has_instance_binding = "\(runtimeModuleName)_has_instance_binding"

@_spi(SwiftGodotRuntimePrivate)
public func isFrameworkWrapper(_ type: Wrapped.Type) -> Bool {
    String(describing: type) == type.godotClassName.description
}

#if !SWIFTGODOT_WITH_MULTI_PROCESS
private let objectIsClassBindLock = NIOLock()
private var cachedObjectIsClassBind: (generation: UInt16, hash: Int64, bind: GDExtensionMethodBindPtr)? = nil
#endif

private func resolveObjectIsClassBind(hash: Int64) -> GDExtensionMethodBindPtr {
    #if !SWIFTGODOT_WITH_MULTI_PROCESS
    let currentGeneration = swiftGodotLibraryGeneration
    if let cached = objectIsClassBindLock.withLock({ cachedObjectIsClassBind }),
       cached.generation == currentGeneration,
       cached.hash == hash {
        return cached.bind
    }
    #endif
    var className = FastStringName("Object")
    var methodName = FastStringName("is_class")
    guard let bind = withUnsafePointer(to: &className.content, { classPtr in
        withUnsafePointer(to: &methodName.content) { methodPtr in
            gi.classdb_get_method_bind(classPtr, methodPtr, hash)
        }
    }) else {
        fatalError("SwiftGodot: Object.is_class (hash \(hash)) is not available in the running Godot (\(gi.godotVersion))")
    }
    #if !SWIFTGODOT_WITH_MULTI_PROCESS
    objectIsClassBindLock.withLockVoid {
        cachedObjectIsClassBind = (currentGeneration, hash, bind)
    }
    #endif
    return bind
}

/// Checks `Object.is_class` using the method-bind hash for the running Godot version,
/// avoiding both the deprecated `object_cast_to` interface and Godot's `ERR_PRINT` on unknown hashes.
func objectIsClass(_ nativeHandle: GodotNativeObjectPointer, _ className: StringName) -> Bool {
    var result = false
    if gi.godotVersion >= .v4_7 {
        // Godot 4.7+: Object.is_class(StringName) -> hash 2619796661
        let bind = resolveObjectIsClassBind(hash: 2619796661)
        var copy = className
        withUnsafePointer(to: &copy.content) { ptr in
            var arg: UnsafeRawPointer? = UnsafeRawPointer(ptr)
            gi.object_method_bind_ptrcall(bind, nativeHandle, &arg, &result)
        }
    } else {
        // Godot 4.5–4.6: Object.is_class(String) -> hash 3927539163
        let bind = resolveObjectIsClassBind(hash: 3927539163)
        var str = GString(className.description)
        withUnsafePointer(to: &str.content) { ptr in
            var arg: UnsafeRawPointer? = UnsafeRawPointer(ptr)
            gi.object_method_bind_ptrcall(bind, nativeHandle, &arg, &result)
        }
    }
    return result
}

private func isNativeRefCounted(_ nativeHandle: GodotNativeObjectPointer) -> Bool {
    objectIsClass(nativeHandle, RefCounted.godotClassName)
}

private func releaseUnadoptedReturn<T: Object>(
    nativeHandle: GodotNativeObjectPointer,
    className: String,
    requestedType: T.Type,
    ownership: ReturnedObjectOwnership
) {
    if ownership == .borrowed {
        return
    }
    print("SwiftGodot: cannot wrap native class '\(className)' as \(requestedType)")
    if requestedType is RefCounted.Type, isNativeRefCounted(nativeHandle) {
        var shouldDestroy = false
        gi.object_method_bind_ptrcall(RefCounted.method_unreference, nativeHandle, nil, &shouldDestroy)
        if shouldDestroy {
            gi.object_destroy(nativeHandle)
        }
    }
}

/// The objects that threads are wrapping now, with the number of threads that use each lock.
private var wrapperCreationLocks: [GodotNativeObjectPointer: (lock: NSRecursiveLock, users: Int)] = [:]
private let wrapperCreationLocksLock = NIOLock()

/// Runs `body` while no other thread makes a wrapper for the same object.
///
/// The lock is for one object and is recursive, because `body` runs the initializer of the user's class. Godot holds
/// the same kind of lock when it calls `bindingCreate` in multi-process mode.
private func withWrapperCreationLock<Result>(for handle: GodotNativeObjectPointer, _ body: () -> Result) -> Result {
    let lock = wrapperCreationLocksLock.withLock {
        let entry = wrapperCreationLocks[handle] ?? (NSRecursiveLock(), 0)
        wrapperCreationLocks[handle] = (entry.lock, entry.users + 1)
        return entry.lock
    }
    lock.lock()
    defer {
        lock.unlock()
        wrapperCreationLocksLock.withLockVoid {
            if let entry = wrapperCreationLocks[handle], entry.users > 1 {
                wrapperCreationLocks[handle] = (entry.lock, entry.users - 1)
            } else {
                wrapperCreationLocks.removeValue(forKey: handle)
            }
        }
    }
    return body()
}

#if SWIFTGODOT_WITH_MULTI_PROCESS
final class ReferenceArray<Element> {
    var items: [Element]

    init(_ items: [Element] = []) {
        self.items = items
    }
}

private func weakifyIfOnlySwiftHolds(_ reference: WrappedReference) {
    if let refCounted = reference.value as? RefCounted, refCounted.getReferenceCount() <= 1 {
        reference.weakify()
    }
}

public func getOrInitSwiftObject<T: Object>(nativeHandle: GodotNativeObjectPointer, ownership: ReturnedObjectOwnership) -> T? {
    var hasInstanceBinding = Foundation.Thread.current.threadDictionary.object(forKey: SwiftGodot_has_instance_binding) as? ReferenceArray<Bool>
    if hasInstanceBinding == nil {
        hasInstanceBinding = ReferenceArray<Bool>()
        Foundation.Thread.current.threadDictionary[SwiftGodot_has_instance_binding] = hasInstanceBinding
    }
    hasInstanceBinding?.items.append(true)

    guard let binding = gi.object_get_instance_binding(nativeHandle, extensionInterface.getLibrary(), &Wrapped.bindingCallback) else {
        return nil
    }

    let reference = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()
    var object = reference.value

    guard var exists = hasInstanceBinding?.items.popLast() else {
        fatalError("Corrupt has_instance_binding.")
    }

    if object == nil {
        // The previous wrapper died, but Godot still keeps the object alive (usually because the wrapper's
        // reference waits for the deferred release). Godot does not call `bindingCreate` again because the
        // binding exists, so make a new wrapper here. `bindSwiftObject` points the recorded binding at it.
        // It is a new wrapper for `handleReturnedObject`: the pending release belongs to the old one.
        // Keep the lock until the new wrapper has its own native reference.
        return withWrapperCreationLock(for: nativeHandle) {
            // Another thread can have made the wrapper while this one waited for the lock.
            object = reference.value
            if object == nil {
                // Godot is about to destroy an object without references. `Wrapped.deinit` leaves it registered.
                if isNativeRefCounted(nativeHandle), let count = currentRefCount(nativeHandle), count < 1 {
                    return nil
                }
                let created: Object? = createSwiftObject(nativeHandle: nativeHandle)
                object = created
                exists = false
            }
            handleReturnedObject(staticType: T.self, object: object, ownership: ownership, isExistingWrapper: exists)
            weakifyIfOnlySwiftHolds(reference)
            return object as? T
        }
    }
    handleReturnedObject(staticType: T.self, object: object, ownership: ownership, isExistingWrapper: exists)
    if reference.isStrong(), let refCounted = object as? RefCounted, refCounted.getReferenceCount() <= 1 {
        // The count can be low only because another thread did not finish the rewrap. Wait, then read it again.
        withWrapperCreationLock(for: nativeHandle) {
            weakifyIfOnlySwiftHolds(reference)
        }
    }

    return object as? T
}

func createSwiftObject<T: Object>(nativeHandle: GodotNativeObjectPointer) -> T? {
    var className: String = ""
    var sc: StringName.ContentType = StringName.zero
    if gi.object_get_class_name(nativeHandle, extensionInterface.getLibrary(), &sc) != 0 {
        let sn = StringName(content: sc)
        className = String(sn)
    } else {
        var result = GString()
        gi.object_method_bind_ptrcall(Object.method_get_class, nativeHandle, nil, &result.content)
        className = result.description
    }

    if let type = typeOfClassOrNearestKnownParent(named: className) {
        let created = type.init(InitContext(handle: nativeHandle, origin: .godot))
        return created as? T
    }

    if isFrameworkWrapper(T.self) {
        let nativeClass = StringName(className)
        if ClassDB.isParentClass(nativeClass, inherits: T.godotClassName) {
            return T(InitContext(handle: nativeHandle, origin: .godot))
        }
        if !ClassDB.classExists(class: nativeClass),
           objectIsClass(nativeHandle, T.godotClassName) {
            return T(InitContext(handle: nativeHandle, origin: .godot))
        }
    }

    print("Object of class \(className) could not be created")
    return nil
}
#else
public func getOrInitSwiftObject<T: Object>(nativeHandle: GodotNativeObjectPointer, ownership: ReturnedObjectOwnership) -> T? {
    if let object = existingSwiftObject(for: nativeHandle) {
        handleReturnedObject(staticType: T.self, object: object, ownership: ownership, isExistingWrapper: true)
        return object as? T
    }
    return withWrapperCreationLock(for: nativeHandle) {
        // Another thread can have made the wrapper while this one waited for the lock.
        if let object = existingSwiftObject(for: nativeHandle) {
            handleReturnedObject(staticType: T.self, object: object, ownership: ownership, isExistingWrapper: true)
            return object as? T
        }
        return wrapReturnedObject(nativeHandle: nativeHandle, ownership: ownership)
    }
}

/// Makes the wrapper for an object that has none. Call this in `withWrapperCreationLock`.
private func wrapReturnedObject<T: Object>(nativeHandle: GodotNativeObjectPointer, ownership: ReturnedObjectOwnership) -> T? {
    var className: String = ""
    var sc: StringName.ContentType = StringName.zero
    if gi.object_get_class_name (nativeHandle, extensionInterface.getLibrary(), &sc) != 0 {
        let sn = StringName(content: sc)
        className = String(sn)
    } else {        
        let _result: GString = GString ()
        gi.object_method_bind_ptrcall (Object.method_get_class, nativeHandle, nil, &_result.content)
        className = _result.description
    }
    // Find the most derived Swift wrapper for `className`.
    // This checks registered user types, generated classes, and ClassDB parents.
    if let ctor = typeOfClassOrNearestKnownParent(named: className) {
        if let typedCtor = ctor as? T.Type {
            let result = typedCtor.init(InitContext(handle: nativeHandle, origin: .godot))
            handleReturnedObject(staticType: T.self, object: result, ownership: ownership, isExistingWrapper: false)
            return result
        }

        // Allow a hand-written framework wrapper that derives from `ctor`.
        // Verify with ClassDB so an unrelated or parent native object returns nil.
        let nativeClass = StringName(className)
        if isFrameworkWrapper(T.self),
           T.godotClassName != ctor.godotClassName,
           ClassDB.isParentClass(T.godotClassName, inherits: ctor.godotClassName),
           ClassDB.isParentClass(nativeClass, inherits: T.godotClassName) {
            let result = T(InitContext(handle: nativeHandle, origin: .godot))
            handleReturnedObject(staticType: T.self, object: result, ownership: ownership, isExistingWrapper: false)
            return result
        }

        releaseUnadoptedReturn(
            nativeHandle: nativeHandle,
            className: className,
            requestedType: T.self,
            ownership: ownership
        )
        return nil
    }

    // Fallback when ClassDB has no known Swift ancestor for `className`.
    // Wrap as `T` only when `T` is a framework class matching the native object.
    if isFrameworkWrapper(T.self) {
        let nativeClass = StringName(className)
        var matches = ClassDB.isParentClass(nativeClass, inherits: T.godotClassName)
        if !matches, !ClassDB.classExists(class: nativeClass),
           objectIsClass(nativeHandle, T.godotClassName) {
            matches = true
        }
        if matches {
            let result = T(InitContext(handle: nativeHandle, origin: .godot))
            handleReturnedObject(staticType: T.self, object: result, ownership: ownership, isExistingWrapper: false)
            return result
        }
    }

    releaseUnadoptedReturn(
        nativeHandle: nativeHandle,
        className: className,
        requestedType: T.self,
        ownership: ownership
    )
    return nil
}
#endif

func referenceFunc(_ userData: UnsafeMutableRawPointer) {
    fatalError()
}

func unreferenceFunc(_ userData: UnsafeMutableRawPointer) {
    fatalError()
}

/// Invoked by Godot 4.7+ (`GDExtensionClassCreateInstance3`) when instantiating one of our
/// registered types. For `RefCounted` subclasses, Godot expects the returned object to carry
/// an owned reference for ClassDB's caller in addition to the Swift wrapper's reference.
func createFunc3(_ userData: UnsafeMutableRawPointer?, _ notifyPostinitialize: GDExtensionBool) -> UnsafeMutableRawPointer? {
    guard let userData else {
        print ("SwiftGodot.createFunc3: Got a nil userData")
        return nil
    }

    let typeAny = Unmanaged<AnyObject>.fromOpaque(userData).takeUnretainedValue()
    guard let type = typeAny as? Wrapped.Type else {
        print ("SwiftGodot.createFunc3: The wrapped value did not contain a type: \(typeAny)")
        return nil
    }

    guard let constructed = constructNativeObject(className: type.godotClassName) else {
        fatalError("SWIFT: It was not possible to construct a \(type.godotClassName.description)")
    }

    let object = type.init(InitContext(
        handle: constructed.handle,
        origin: .gdscript,
        ownsInitialReference: constructed.ownsInitialReference,
        notifyPostinitialize: false
    ))

    guard let wrapper = object.wrapper else {
        fatalError("SwiftGodot.createFunc3: wrapper should have been created during binding")
    }

    if notifyPostinitialize != 0 {
        _notifyPostinitialize(object)
    }

    // Hand ClassDB's caller its own reference in addition to the one Swift adopted.
    if let refCounted = object as? RefCounted {
        _ = refCounted.reference()
    }

    wrapper.strongify()
    return constructed.handle
}

/// Invoked by Godot 4.5–4.6 (`GDExtensionClassCreateInstance2`) when instantiating one of our
/// registered types. Godot's caller will call `init_ref()` after we return.
func createFunc2(_ userData: UnsafeMutableRawPointer?, _ notifyPostinitialize: GDExtensionBool) -> UnsafeMutableRawPointer? {
    guard let userData else {
        print ("SwiftGodot.createFunc2: Got a nil userData")
        return nil
    }

    let typeAny = Unmanaged<AnyObject>.fromOpaque(userData).takeUnretainedValue()
    guard let type = typeAny as? Wrapped.Type else {
        print ("SwiftGodot.createFunc2: The wrapped value did not contain a type: \(typeAny)")
        return nil
    }

    guard let constructed = constructNativeObject(className: type.godotClassName) else {
        fatalError("SWIFT: It was not possible to construct a \(type.godotClassName.description)")
    }

    let object = type.init(InitContext(
        handle: constructed.handle,
        origin: .gdscript,
        ownsInitialReference: constructed.ownsInitialReference,
        notifyPostinitialize: false
    ))

    guard let wrapper = object.wrapper else {
        fatalError("SwiftGodot.createFunc2: wrapper should have been created during binding")
    }

    // Deliver POSTINITIALIZE before strongifying: if `_notification` makes and drops a
    // temporary `Variant(self)` (1 -> 2 -> 1), the reference callback weakens `wrapper`,
    // which would undo an earlier `strongify()` and lose the Swift instance on return.
    if notifyPostinitialize != 0 {
        _notifyPostinitialize(object)
    }

    wrapper.strongify()
    return constructed.handle
}

func recreateFunc(_ userData: UnsafeMutableRawPointer?, godotObjectHandle: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    //print ("SWIFT: Recreate object userData:\(String(describing: userData))")
    guard let userData else {
        print ("Got a nil userData")
        return nil
    }
    
    guard let godotObjectHandle else {
        return nil
    }
    
    let typeAny = Unmanaged<AnyObject>.fromOpaque(userData).takeUnretainedValue()
    guard let type  = typeAny as? Wrapped.Type else {
        print ("SwiftGodot.recreateFunc: The wrapped value did not contain a type: \(typeAny)")
        return nil
    }
    #if SWIFTGODOT_WITH_MULTI_PROCESS
    let object = type.init(InitContext(handle: godotObjectHandle, origin: .gdscript))
    guard let wrapper = object.wrapper else { return nil }
    wrapper.strongify()
    #else
    let object = type.init(InitContext(handle: godotObjectHandle, origin: .gdscript))

    // Just like in createFunc
    // we need to make this a strong reference, or it dies before we return
    guard let wrapper = object.wrapper else {
        fatalError("SwiftGodot.recreateFunc: wrapper should have been created during binding")
    }

    wrapper.strongify()
    #endif

    // `create_instance_func` and `recreate_instance_func` do NOT return the same thing:
    //
    //   GDExtensionObjectPtr        (*GDExtensionClassCreateInstance)(void *userdata);
    //   GDExtensionClassInstancePtr (*GDExtensionClassRecreateInstance)(void *userdata, GDExtensionObjectPtr);
    //
    // Create returns the Godot object.  Recreate returns the *instance data*, which Godot assigns
    // straight to `_extension_instance` (`Object::reset_internal_extension`).  Every callback in
    // this file - `notificationFunc`, `validatePropertyFunc`, `freeFunc`, the virtual dispatchers -
    // reads that pointer back as an `Unmanaged<WrappedReference>`.
    //
    // Returning `godotObjectHandle` here therefore left `_extension_instance` holding an
    // `Object *`, and the first notification after a hot reload - `NOTIFICATION_EXTENSION_RELOADED`,
    // sent by `GDExtension::finish_reload` - read it as a `WrappedReference` and jumped through a
    // garbage vtable.  That crash was the whole reason GDExtension hot reload did not work for
    // SwiftGodot.
    //
    // `bindSwiftObject` has already installed exactly this pointer via `object_set_instance`, with
    // the retain that `freeFunc` balances, so returning it unretained leaves ownership identical to
    // the create path: Godot writes back the value that is already there.
    return Unmanaged.passUnretained(wrapper).toOpaque()
}

//
// This is invoked to release any Subtyped objects we created
//
func freeFunc (_ userData: UnsafeMutableRawPointer?, _ objectHandle: UnsafeMutableRawPointer?) {
//    #if true
//    // Just needed for debugging
//    let typeAny = Unmanaged<AnyObject>.fromOpaque(userData!).takeUnretainedValue()
//    guard let type  = typeAny as? Wrapped.Type else {
//        print ("SWIFT: FreeFunc wrapped value did not contain a type: \(typeAny)")
//        return
//    }
//    print ("SWIFT: Destroying object, userData: \(typeAny) objectHandle: \(objectHandle)")
//    #endif

    guard let objectHandle else { return }
    // Release the unmanaged reference that was retained in bindGodotInstance()
    Unmanaged<WrappedReference>.fromOpaque(objectHandle).release()
}

func notificationFunc (ptr: UnsafeMutableRawPointer?, code: Int32, reversed: UInt8) {
    guard let ptr else { return } 
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return }
    instance._notification(code: Int(code), reversed: reversed != 0)
}

func validatePropertyFunc(ptr: UnsafeMutableRawPointer?, _info: UnsafeMutablePointer<GDExtensionPropertyInfo>?) -> UInt8 {
    guard let ptr else { return 0 }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return 0 }
    guard let info = _info?.pointee else { return 0 }
    guard let namePtr = info.name,
          let classNamePtr = info.class_name,
          let infoHintPtr = info.hint_string else {
        return 0
    }
    guard let ptype = Variant.GType(rawValue: Int64(info.type.rawValue)) else { return 0 }
    let pname = StringName(fromPtr: namePtr)
    let className = StringName(fromPtr: classNamePtr)
    let hint = PropertyHint(rawValue: Int64(info.hint)) ?? .none
    let hintStr = GString(content: infoHintPtr.load(as: Int64.self))
    let usage = PropertyUsageFlags(rawValue: Int(info.usage))

    var pinfo = PropInfo(propertyType: ptype, propertyName: pname, className: className, hint: hint, hintStr: hintStr, usage: usage)
    if instance._validateProperty(&pinfo) {
        // The problem with the code below is that it does not make a copy of the StringName and String,
        // and passes a reference that we will destroy right away when `pinfo` goes out of scope.
        //
        // For now, we just update the usage, type and hint but we need to find a solution for those other fields
        //let native = pinfo.makeNativeStruct()
        _info?.pointee.usage = UInt32(pinfo.usage.rawValue)
        _info?.pointee.hint = UInt32(pinfo.hint.rawValue)
        _info?.pointee.type = GDExtensionVariantType(GDExtensionVariantType.RawValue (pinfo.propertyType.rawValue))

        return 1
    }
    return 0
}

/// Allows subclasses to override the behavior of `set()` via our own `_set()` function.
/// - Returns:
/// Returns 0 if there is no special handling of the named property. This allows the normal behavior of get() to work, so classes which subclass `_set()` don't have to (and indeed,
/// should NOT) respond with 1 for standard properties.  When 1 is returned, you are indicating that the value passed in valuePtr was stored/retained.
func setFunc(ptr: UnsafeMutableRawPointer?, namePtr: UnsafeRawPointer?, valuePtr: UnsafeRawPointer? ) -> UInt8
{
    guard let ptr,
        let valuePtr else { return 0 }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return 0 }
    let pname = StringName(fromPtr: namePtr)
    
    // A Godot Nil arrives as nil, and `_set` must see it so that a property can be cleared.
    let variant = Variant(copying: valuePtr.bindMemory(to: VariantContent.self, capacity: 1).pointee)
    return instance._set(property: pname, value: variant) ? 1 : 0
}

/// Allows subclasses to override the behavior of `get()` via our own `_get()` function.
/// - Returns:
/// Returns 0 if there is no special handling of the named property. This allows the normal behavior of get() to work, so classes which subclass `_get()` don't have to (and indeed,
/// should NOT) respond with 1 for standard properties.  When 1 is returned, retValuePtr will point to a Variant representing the value of the property.
func getFunc(ptr: UnsafeMutableRawPointer?, namePtr: UnsafeRawPointer?, retValuePtr: UnsafeMutableRawPointer?) -> UInt8 {
    guard let ptr else { return 0 }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return 0 }
    let pname = StringName(fromPtr: namePtr)

    let result = instance._get(property: pname)
    switch consume result {
        case .unhandledProperty:
            return 0
        case let .variant(fastVariant):
            if let fastVariant {
                retValuePtr?.storeBytes(of: fastVariant.content, as: VariantContent.self)
                fastVariant.unsafelyForget() // Godot assumed ownership over `fastVariant.content`
                return 1
            }
    }
    return 0
}

/// If our instance overrides `_getPropertyList(), we return those properties to Godot. Godot treats these
/// as additive to any existing properties the object has, and thus doesn't allow us to directly override getPropertyList()
func propertyListFunc(ptr: UnsafeMutableRawPointer?, countPtr: UnsafeMutablePointer<UInt32>?) -> UnsafePointer<GDExtensionPropertyInfo>? {
    guard let ptr else { return nil }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return nil }

    if let propertyList = instance._getPropertyList(), !propertyList.isEmpty {
        let propertyListData = propertyList.map { $0.makeOwnedNativeStruct() }
        let storage = propertyListData.map { $0.0 }
        let buffer = UnsafeMutableBufferPointer<GDExtensionPropertyInfo>.allocate(capacity: propertyListData.count)
        for (index, item) in propertyListData.enumerated() {
            buffer.initializeElement(at: index, to: item.1)
        }
        let basePtr = UnsafePointer(buffer.baseAddress!)
        instance.activePropertyLists[basePtr] = PropertyListSnapshot(storage: storage, buffer: buffer)

        countPtr?.pointee = UInt32(propertyListData.count)
        return basePtr
    }

    countPtr?.pointee = 0
    return nil
}

/// Frees a property-list snapshot returned by `propertyListFunc`.
func propertyListFreeFunc2(
    ptr: UnsafeMutableRawPointer?,
    list: UnsafePointer<GDExtensionPropertyInfo>?,
    count: UInt32
) {
    // Godot may invoke the free callback even when `propertyListFunc` returned nil.
    guard let ptr, let list else { return }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return }
    instance.activePropertyLists.removeValue(forKey: list)
}

/// Allows subclasses to override the behavior of `propertyCanRevert()` via our own `_propertyCanRevert()` function.
/// - Returns:
/// Returns 0 if the property doesn't support reverting, or 1 if it does. Note that Godot doesn't treat this response as definitive, instead if it finds any 1 response
/// in its known hierarchy then it treats the overall response as a 1/true.
func canRevertFunc(ptr: UnsafeMutableRawPointer?, namePtr: UnsafeRawPointer?) -> UInt8 {
    guard let ptr else { return 0 }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return 0 }
    let pname = StringName(fromPtr: namePtr)
    
    var canRevert: Bool = false
    switch instance._propertyCanRevert(property: pname)
    {
        case .unhandledProperty:
            return 0
        case .handledProperty(let result):
            return result ? 1 : 0
    }

    return 0
}

/// Allows subclasses to override the behavior of `propertyGetRevert()` via our own `_propertyGetRevert()` function.
/// - Returns:
/// Returns 0 if no there is no revert available for the named property. If there is, returns 1 and supplies a Variant in the retValuePtr parameter, representing the
/// reverted value for the named property.
func getRevertFunc(ptr: UnsafeMutableRawPointer?, namePtr: UnsafeRawPointer?, retValuePtr: UnsafeMutableRawPointer?) -> UInt8 {
    guard let ptr else { return 0 }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return 0 }
    let pname = StringName(fromPtr: namePtr)

    let result = instance._propertyGetRevert(property: pname)
    switch consume result {
        case .unhandledProperty:
            return 0
        case let .variant(fastVariant):
            if let fastVariant {
                retValuePtr?.storeBytes(of: fastVariant.content, as: VariantContent.self)
                fastVariant.unsafelyForget() // Godot assumed ownership over `fastVariant.content`
                return 1
            }
    }
    
    return 0
}

#if SWIFTGODOT_WITH_MULTI_PROCESS
// This is invoked to take a reference on the object and ensure our Swift-land object
// does not go away while the object is in use.
func bindingReference(_ token: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?, _ reference: UInt8) -> UInt8 {
    guard let binding else { return 0 }
    let ref = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()
    weak var refCounted = ref.value as? RefCounted

    guard let rc = refCounted?.getReferenceCount() else {
        // unreference() was called by Wrapped.deinit, so we allow the object to be destroyed.
        return 1
    }
    
    if reference != 0 {
        // In addition to a reference by SwiftGodot, Godot also retained a reference.
        if rc == 2 {
            if let refCounted, refCounted.handle != nil {
                ref.strongify()
            }
        }
    } else {
        // Only SwiftGodot holds a reference, so we make the Wrapped's deinit available.
        if rc == 1 {
            if let refCounted, refCounted.handle != nil {
                ref.weakify()
            }
        }
    }
    
    // As long as the Wrapped's deinit is not called, we do not allow the object to be destroyed.
    return 0
}

/// Makes the binding of one extension token for `instance`.
///
/// Godot keeps one binding for each token, and calls `bindingFree` for each of them when it destroys the object. Two
/// extensions that share this runtime thus have two bindings for the same object, and both point to one
/// `WrappedReference`. The live tables hold that reference only until the first `bindingFree`, so each binding retains it.
func bindingCreate (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    guard let instance else { return nil }

    // Adoption (`init(nativeHandle:)`): the wrapper exists already and is in the live tables,
    // and this call is only how it gets recorded as this runtime's binding.  Return before the
    // `has_instance_binding` bookkeeping below, which belongs to `getOrInitSwiftObject` and has
    // no frame on this thread here.
    if let reference = liveWrappedReference(for: instance) {
        return Unmanaged<WrappedReference>.passRetained(reference).toOpaque()
    }

    guard let object: Object = createSwiftObject(nativeHandle: instance) else { return nil }
    guard let reference = object.wrapper else {
        fatalError("WrappedReference is not created for object.")
    }

    if let handle = object.handle {
        let type = Swift.type(of: object)
        let frameworkType = String(describing: type) == type.godotClassName.description
        tableLock.withLockVoid {
            if frameworkType {
                liveFrameworkObjects[handle] = reference
            } else {
                liveSubtypedObjects[handle] = reference
            }
        }
    }

    guard let hasInstanceBinding = Foundation.Thread.current.threadDictionary.object(forKey: SwiftGodot_has_instance_binding) as? ReferenceArray<Bool> else {
        fatalError("has_instance_binding is not found.")
    }
    hasInstanceBinding.items[hasInstanceBinding.items.count - 1] = false

    return Unmanaged<WrappedReference>.passRetained(reference).toOpaque()
}

func bindingFree (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?) {
    ObjectFreeObservers.objectFreed(instance)
    guard let binding else { return }
    // Release the retain of this binding. Another extension's binding can still use the same reference.
    let reference = Unmanaged<WrappedReference>.fromOpaque(binding).takeRetainedValue()

    if let obj = reference.value {
        if let handle = obj.handle {
            tableLock.withLockVoid {
                if liveFrameworkObjects.removeValue(forKey: handle) == nil {
                    _ = liveSubtypedObjects.removeValue(forKey: handle)
                }
            }
            removePendingReleaseHandle(handle)
        }
        obj.handle = nil
    } else if let instance {
        tableLock.withLockVoid {
            if liveFrameworkObjects.removeValue(forKey: instance) == nil {
                _ = liveSubtypedObjects.removeValue(forKey: instance)
            }
        }
        removePendingReleaseHandle(instance)
    } else {
        print("bindingFree: instance was nil")
    }
}
#else
func userTypeBindingCreate (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    // Reached when this runtime records a binding for an object it did not create (see
    // `recordAdoptedInstanceBinding`); the wrapper is already in the live tables.  Godot-cpp
    // returns nothing here, and so do we when there is no wrapper of ours to record.
    guard let instance, let reference = liveWrappedReference(for: instance) else { return nil }
    return Unmanaged<WrappedReference>.passUnretained(reference).toOpaque()
}

func userTypeBindingFree (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?) {
    ObjectFreeObservers.objectFreed(instance)
    if let binding {
        let reference = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()
        if let obj = reference.value {
            let handle = obj.handle

            tableLock.withLockVoid {
                if let handle {
                    let removed = liveSubtypedObjects.removeValue(forKey: handle)
                    if removed == nil {
                        print ("SWIFT ERROR: attempt to release user object we were not aware of: \(obj))")
                    }
                } else {
                    print ("SWIFT ERROR: the object being released already had a nil handle")
                }
            }

            // If the object was queued for destruction, remove it from that queue
            if let handle {
                removePendingReleaseHandle(handle)
            }
            obj.handle = nil
        } else if let instance {
            // For RefCounted objects, `reference.value` is already nil once the Swift wrapper
            // has deinitialized; remove the stale table entry and any queued deferred release.
            tableLock.withLockVoid {
                let removed = liveSubtypedObjects.removeValue(forKey: instance)
                if removed == nil {
                    print ("SWIFT ERROR: attempt to release user object we were not aware of: \(instance))")
                }
            }
            removePendingReleaseHandle(instance)
        } else {
            print("userTypeBindingFree: instance was nil")
        }
    }
}

// This is invoked to take a reference on the object and ensure our Swift-land object
// does not go away while the object is in use.
func userTypeBindingReference(_ token: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?, _ reference: UInt8) -> UInt8 {
    guard let binding else { return 0 }
    let ref = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()
    weak var refCounted = ref.value as? RefCounted

    guard let rc = refCounted?.getReferenceCount() else {
        // unreference() was called by Wrapped.deinit, so we allow the object to be destroyed.
        return 1
    }
    
    if reference != 0 {
        // In addition to a reference by SwiftGodot, Godot also retained a reference.
        if rc == 2 {
            if let refCounted, refCounted.handle != nil {
                ref.strongify()
            }
        }
    } else {
        // Only SwiftGodot holds a reference, so we make the Wrapped's deinit available.
        if rc == 1 {
            if let refCounted, refCounted.handle != nil {
                ref.weakify()
            }
        }
    }
    
    // As long as the Wrapped's deinit is not called, we do not allow the object to be destroyed.
    return 0
}

func frameworkTypeBindingReference(_ token: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?, _ reference: UInt8) -> UInt8 {
    guard let binding else { return 0 }

    let ref = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()
    weak var refCounted = ref.value as? RefCounted
    guard let rc = refCounted?.getReferenceCount() else {
        // unreference() was called by Wrapper.deinit, so we allow the object to be destroyed.
        return 1
    }
    
    if reference != 0 {
        // In addition to a reference by SwiftGodot, Godot also retained a reference.
        if rc == 2 {
            if let refCounted, refCounted.handle != nil {
                ref.strongify()
            }
        }
    } else {
        // Only SwiftGodot holds a reference, so we make the Wrapped's deinit available.
        if rc == 1 {
            if let refCounted, refCounted.handle != nil {
                ref.weakify()
            }
        }
    }
    
    // As long as the Wrapped's deinit is not called, we do not allow the object to be destroyed.
    return 0
}

func frameworkTypeBindingCreate (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    // This is called from object_get_instance_binding, which is how this runtime records a
    // binding for an object it did not create (see `recordAdoptedInstanceBinding`).  The wrapper
    // is in the live tables by then, and it - not the object pointer - is what the free and
    // reference callbacks expect to be handed back.
    guard let instance, let reference = liveWrappedReference(for: instance) else { return nil }
    return Unmanaged<WrappedReference>.passUnretained(reference).toOpaque()
}

func frameworkTypeBindingFree (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?) {
    ObjectFreeObservers.objectFreed(instance)
    if let binding {
        let reference = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()

        if let obj = reference.value {
            let handle = obj.handle
            tableLock.withLockVoid {
                if let handle {
                    // A user type that rebound this reference moved it to the other table.
                    let removed = liveFrameworkObjects.removeValue(forKey: handle)
                        ?? liveSubtypedObjects.removeValue(forKey: handle)
                    if removed == nil {
                        print ("SWIFT ERROR: attempt to release framework object we were not aware of: \(obj))")
                    }
                } else {
                    print ("SWIFT ERROR: the object being released already had a nil handle")
                }
            }

            // We use this opportunity to clear the handle on the object, to make sure we do not accidentally
            // invoke methods for objects that have been disposed by Godot.
            if let handle {
                removePendingReleaseHandle(handle)
            }
            obj.handle = nil
        } else if let instance {
            // For RefCounted objects, the call to `reference.value` will already be nil,
            // we can just remove the handle.
            tableLock.withLockVoid {
                let removed = liveFrameworkObjects.removeValue(forKey: instance)
                    ?? liveSubtypedObjects.removeValue(forKey: instance)
                if removed == nil {
                    print ("SWIFT ERROR: attempt to release object we were not aware of: \(instance))")
                }
            }
            removePendingReleaseHandle(instance)
        } else {
            print("frameworkTypeBindingFree: instance was nil")
        }
    }
}
#endif

/// This function is called by Godot to invoke our callable, and contains our context in `userData`,
/// pointer to Variants, an argument count, and a way of returing an error.
/// We extract the arguments and call  the CallableWrapper.invoke.
func invokeWrappedCallable(wrapperPtr: UnsafeMutableRawPointer?, pargs: UnsafePointer<UnsafeRawPointer?>?, argc: Int64, retPtr: UnsafeMutableRawPointer?, err: UnsafeMutablePointer<GDExtensionCallError>?) {
    guard let wrapperPtr else { return }
    
    withArguments(pargs: pargs, argc: argc) { arguments in
        wrapperPtr
            .assumingMemoryBound(to: CallableWrapper.self)
            .pointee
            .invoke(arguments: arguments, retPtr: retPtr, err: err)
    }
}

func freeCallableWrapper(wrapperPtr: UnsafeMutableRawPointer?) {
    guard let wrapperPtr = wrapperPtr?.assumingMemoryBound(to: CallableWrapper.self) else { return }
    wrapperPtr.deinitialize(count: 1)
    wrapperPtr.deallocate()
}

/// Equality, hashing and ordering for a wrapper that carries an `identity`: two such
/// callables compare equal when they share the identity object, even though each owns a
/// separate wrapper.  This lets a caller build an equal `Callable` later - to disconnect
/// - without keeping the connected one alive.
func callableWrapperIdentityEqual(a: UnsafeMutableRawPointer?, b: UnsafeMutableRawPointer?) -> GDExtensionBool {
    guard let a, let b else { return 0 }
    let ia = a.assumingMemoryBound(to: CallableWrapper.self).pointee.identity
    let ib = b.assumingMemoryBound(to: CallableWrapper.self).pointee.identity
    return ia != nil && ia === ib ? 1 : 0
}

func callableWrapperIdentityLessThan(a: UnsafeMutableRawPointer?, b: UnsafeMutableRawPointer?) -> GDExtensionBool {
    guard let a, let b else { return 0 }
    let ia = a.assumingMemoryBound(to: CallableWrapper.self).pointee.identity.map { ObjectIdentifier($0) }
    let ib = b.assumingMemoryBound(to: CallableWrapper.self).pointee.identity.map { ObjectIdentifier($0) }
    guard let ia, let ib else { return 0 }
    return ia < ib ? 1 : 0
}

func callableWrapperIdentityHash(wrapperPtr: UnsafeMutableRawPointer?) -> UInt32 {
    guard let identity = wrapperPtr?.assumingMemoryBound(to: CallableWrapper.self).pointee.identity else { return 0 }
    return UInt32(truncatingIfNeeded: ObjectIdentifier(identity).hashValue)
}

struct CallableWrapper {
    let function: (borrowing Arguments) -> Variant?

    /// When set, the callable's equality and hash come from this object rather than from
    /// the wrapper's address, and the wrapper keeps the object alive for as long as Godot
    /// keeps the callable.
    var identity: AnyObject? = nil
        
    func invoke(arguments: borrowing Arguments, retPtr: UnsafeMutableRawPointer?, err: UnsafeMutablePointer<GDExtensionCallError>?) {
        if let methodRet = function(arguments) {
            gi.variant_new_copy(retPtr, &methodRet.content)            
        }
        err?.pointee.error = GDEXTENSION_CALL_OK
    }
    
    @available(*, deprecated, message: "Use version taking `@escaping (borrowing Arguments) -> Variant?` instead.")    
    static func callableVariantContent(wrapping function: @escaping ([Variant?]) -> Variant?) -> Callable.ContentType {
        callableVariantContent { (arguments: borrowing Arguments) in
            let array = Array(arguments)
            let result = function(array)
            return result
        }
    }
    
    static func callableVariantContent(wrapping function: @escaping (borrowing Arguments) -> Variant?, identity: AnyObject? = nil) -> Callable.ContentType {
        let wrapperPtr = UnsafeMutablePointer<Self>.allocate(capacity: 1)
        wrapperPtr.initialize(to: Self(function: function, identity: identity))

        var cci = GDExtensionCallableCustomInfo2(
            callable_userdata: wrapperPtr,
            token: extensionInterface.getLibrary(),
            object_id: 0,
            call_func: invokeWrappedCallable,
            is_valid_func: nil,
            free_func: freeCallableWrapper,
            hash_func: nil,
            equal_func: nil,
            less_than_func: nil,
            to_string_func: nil,
            get_argument_count_func: nil)
        if identity != nil {
            cci.hash_func = callableWrapperIdentityHash
            cci.equal_func = callableWrapperIdentityEqual
            cci.less_than_func = callableWrapperIdentityLessThan
        }
        var content: Callable.ContentType = Callable.zero
        gi.callable_custom_create2(&content, &cci)
        return content
    }
}

// This is a temporary hack until we get proper WeakReference support
// so we can clear the internal dictionaries when a domain is shut down.
///
public func getActiveHandles() -> [GodotNativeObjectPointer] {
    var handles: [GodotNativeObjectPointer] = []
    for x in liveFrameworkObjects {
        handles.append(x.key)
    }
    for x in liveSubtypedObjects {
        handles.append(x.key)
    }
    return handles
}

public func clearHandles(_ handles: [GodotNativeObjectPointer]) {
    for handle in handles {
        if let reference = liveFrameworkObjects.removeValue(forKey: handle) {
            // A binding can keep the reference, but the reference must not keep the wrapper after this.
            reference.weakify()
        } else {
            liveSubtypedObjects.removeValue(forKey: handle)
        }
    }
}

/// Looks up the class at runtime
func mangledGodotTypeNames(for className: String) -> [String] {
    [godotModuleName, runtimeModuleName].map { moduleName in
        "\(moduleName.count)\(moduleName)\(className.count)\(className)C"
    }
}

fileprivate func lookupGodotType(named className: String) -> AnyClass? {
    // The format is:
    // MODULE: LENGHT + String
    // Type: LENGHT + String
    // C
    //
    // So "SwiftGodot.Node" becomes "10SwiftGodot4NodeC".
    //
    let candidates = mangledGodotTypeNames(for: className)
    for typeCode in candidates {
#if canImport(UIKit) || canImport(AppKit)
        if let ctor = NSClassFromString(typeCode) {
            return ctor
        }
#else
        if let ctor = _typeByName(typeCode) {
            return ctor as? AnyClass
        }
#endif
    }
    return nil
}
/// Find existing Godot or User `Wrapped.Type` having a `className`
func typeOfClass(named className: String) -> Object.Type? {
    if let userType = userTypes[className] {
        return userType
    }
    if let type = lookupGodotType(named: className) as? Object.Type {
        return type
    }
    return nil
}

/// Returns the Swift type registered with Godot under `className`, if any.
///
/// Only types registered from Swift via `register(type:)` are considered; built-in Godot
/// classes are not returned. Script languages built on ``ScriptExtension`` use this to
/// resolve a script class name to its compiled Swift type.
public func registeredUserType(named className: String) -> Object.Type? {
    userTypes[className]
}

/// What a discarded wrapper still owes. See ``releaseSwiftBinding(for:)``.
private struct DiscardedBinding {
    /// The native references that the discarded wrappers did not release.
    var nativeReferences = 0
    /// The reference that Godot still has as the object's instance data, if the old wrapper was a user type.
    var instanceData: WrappedReference? = nil
}

/// Discards the Swift wrapper, if any, that is currently bound to `handle`.
///
/// Godot allows one instance binding per object. A wrapper surfaced earlier must be detached
/// before a different Swift type is bound to that object. The detached wrapper reports
/// ``Wrapped/isValid`` as `false`; callers must not use it again.
///
/// The binding is discarded also when its wrapper is already dead, because Godot still has it.
///
/// - Returns: What the caller must release after it binds the new wrapper. An earlier release can destroy the object.
private func releaseSwiftBinding(for handle: GodotNativeObjectPointer) -> DiscardedBinding {
    let (reference, wasUserType) = tableLock.withLock {
        (liveSubtypedObjects[handle] ?? liveFrameworkObjects[handle], liveSubtypedObjects[handle] != nil)
    }
    guard let reference else { return DiscardedBinding() }

    // The free callback drops the deferred releases of this object and clears the handle of a live wrapper, so
    // neither of them releases its native reference later.
    var discarded = DiscardedBinding(
        nativeReferences: pendingReleaseCount(for: handle),
        instanceData: wasUserType ? reference : nil
    )
    if reference.value is RefCounted {
        discarded.nativeReferences += 1
    }

    // The callback uses `reference` and removes its table entry, so keep both until it returns.
    withExtendedLifetime(reference) {
        gi.object_free_instance_binding(handle, extensionInterface.getLibrary())
        tableLock.withLockVoid {
            liveFrameworkObjects.removeValue(forKey: handle)
            liveSubtypedObjects.removeValue(forKey: handle)
        }
        reference.value?.handle = nil
        reference.weakify()
    }
    return discarded
}

/// Binds a compiled Swift `type` to an object that Godot already constructed.
///
/// This lets a script language attach a registered Swift type to a node. Any wrapper that was
/// surfaced for the object is discarded first; see ``releaseSwiftBinding(for:)``.
///
/// - Parameters:
///   - type: A type registered via `register(type:)`.
///   - handle: The live Godot object to bind to.
/// - Returns: The bound Swift instance.
public func bindScriptInstance(ofType type: Object.Type, to handle: GodotNativeObjectPointer) -> Object {
    withWrapperCreationLock(for: handle) {
        let discarded = releaseSwiftBinding(for: handle)
        // Someone else made this object. `object_set_instance_binding` is only for its creator: after
        // `object_free_instance_binding`, Godot would not call the callbacks of a binding that it sets.
        let object = type.init(InitContext(handle: handle, origin: .adoptedHandle))
        _ = object.wrapper?.strongify()

        // Godot replaced its instance data only if it knows the new type.
        if let instanceData = discarded.instanceData, userTypes[String(describing: type)] != nil {
            Unmanaged<WrappedReference>.passUnretained(instanceData).release()
        }
        // The new wrapper has its own native reference now, so these releases cannot destroy the object.
        for _ in 0..<discarded.nativeReferences {
            var isLast = false
            gi.object_method_bind_ptrcall(RefCounted.method_unreference, handle, nil, &isLast)
        }
        return object
    }
}

func typeOfClassOrNearestKnownParent(named className: String) -> Object.Type? {
    var current = StringName(className)

    while current != "" {
        if let type = typeOfClass(named: current.description) {
            return type
        }

        current = ClassDB.getParentClass(current)
    }

    return nil
}
