//
//  EntryPoint.swift: This is where Godot calls initially into the plugin
//
//  Created by Miguel de Icaza on 3/24/23.
//
//

import GDExtension

#if os(Windows)
import WinSDK

/// On Windows, Godot unloads GDExtension DLLs via `FreeLibrary` during shutdown.
/// That cascades into unloading the Swift/Foundation runtime DLLs, and Foundation's
/// `DLL_PROCESS_DETACH` runs its Fiber-Local-Storage / activation-context teardown
/// *under the loader lock*, where it deadlocks:
///
///     ntdll!LdrUnloadDll -> kernelbase!FreeLibrary -> Foundation detach
///         -> kernelbase!FlsFree / FlsSetValue -> (hang)
///
/// Pinning these modules (`GET_MODULE_HANDLE_EX_FLAG_PIN`) makes them permanent, so
/// `FreeLibrary` never unloads them and the deadlocking detach path is never taken.
/// The runtime is then only torn down at real process exit via `ExitProcess`, where
/// `DllMain` receives `lpReserved != NULL` ("process terminating") and skips the
/// problematic cleanup entirely. This lets the process exit cleanly instead of
/// hanging on shutdown once a SwiftGodot extension has been loaded.
private func pinSwiftRuntimeModules() {
    // The PIN flag is a plain macro in the Windows headers; spell it out to avoid
    // depending on whether it is surfaced by the WinSDK Swift overlay.
    let GET_MODULE_HANDLE_EX_FLAG_PIN: DWORD = 0x0000_0001

    // Only the runtime DLLs that carry process-wide state / teardown need pinning.
    // Each is pinned only if already loaded (no LOAD flag is passed), so missing
    // optional components are simply skipped.
    let modules = [
        "Foundation.dll",
        "FoundationEssentials.dll",
        "FoundationInternationalization.dll",
        "FoundationNetworking.dll",
        "FoundationXML.dll",
        "_FoundationICU.dll",
        "swiftCore.dll",
        "swift_Concurrency.dll",
        "swiftDispatch.dll",
        "dispatch.dll",
        "BlocksRuntime.dll",
    ]
    for name in modules {
        name.withCString(encodedAs: UTF16.self) { wname in
            var handle: HMODULE?
            _ = GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_PIN, wname, &handle)
        }
    }
}
#endif

public protocol ExtensionInterface {
    func initClass(type: AnyClass) -> Bool

    func initClasses()

    func variantShouldDeinit(variant: Variant?, content: UnsafeRawPointer) -> Bool

    func objectShouldDeinit(object: Wrapped) -> Bool

    func objectInited(object: Wrapped)

    func objectDeinited(object: Wrapped)

    func objectInstanceId(for handle: GodotNativeObjectPointer) -> GDObjectInstanceID

    func objectIsValid(handle: GodotNativeObjectPointer, instanceId: GDObjectInstanceID, domainId: UInt8) -> Bool

    func variantInited(variant: Variant, content: UnsafeMutableRawPointer)

    func variantDeinited(variant: Variant, content: UnsafeMutableRawPointer)

    func getLibrary() -> UnsafeMutableRawPointer

    /// Points the interface at the GDExtension that Godot is currently calling into.
    ///
    /// Godot dereferences the library token every registration call hands it as the `GDExtension`
    /// object that owns the class, and that object dies when the extension is unloaded. The
    /// runtime dylib outlives those cycles - a Swift dylib carries ObjC metadata, so dyld never
    /// unloads it, and its globals survive an unload/load pair - so a token cached at the first
    /// load is dangling from the second load on. Implementations that hold a token follow the live
    /// extension through this; ones that resolve it per call ignore it, which is what the default
    /// no-op is for.
    func setLibrary(_ library: UnsafeMutableRawPointer)

    func getProcAddr() -> OpaquePointer

    func sameDomain(handle: UnsafeRawPointer) -> Bool

    func getCurrenDomain() -> UInt8

    var classDBReady: Bool { get set }

    var pendingInitializers: [()->()] { get set }
}

public extension ExtensionInterface {
    func initClass(type: AnyClass) -> Bool {
        true
    }

    // Register any general Godot classes/methods here. Anything registered here must also be
    // unregistered on deinit, or a hot reload leaves it dangling in ClassDB.
    func initClasses() {
    }

    func setLibrary(_ library: UnsafeMutableRawPointer) {}

    func objectInstanceId(for handle: GodotNativeObjectPointer) -> GDObjectInstanceID {
        gi.object_get_instance_id(handle)
    }

    func objectIsValid(handle: GodotNativeObjectPointer, instanceId: GDObjectInstanceID, domainId: UInt8) -> Bool {
        gi.object_get_instance_from_id(instanceId) == handle
    }
}

class LibGodotExtensionInterface: ExtensionInterface {

    /// If your application is crashing due to the Variant leak fixes, please
    /// enable this flag, and provide me with a test case, so I can find that
    /// pesky scenario.
    public let  experimentalDisableVariantUnref = false

    private var library: GDExtensionClassLibraryPtr
    private let getProcAddrFun: GDExtensionInterfaceGetProcAddress
    private var initedClasses = Set<ObjectIdentifier>()

    public init(library: GDExtensionClassLibraryPtr, getProcAddrFun: GDExtensionInterfaceGetProcAddress) {
        self.library = library
        self.getProcAddrFun = getProcAddrFun
    }

    public func initClass(type: AnyClass) -> Bool {
        initedClasses.insert(ObjectIdentifier(type)).inserted
    }

    public func variantShouldDeinit(variant: Variant?, content: UnsafeRawPointer) -> Bool {
        return !experimentalDisableVariantUnref
    }

    public func objectShouldDeinit(object: Wrapped) -> Bool {
        return true
    }

    public func objectInited(object: Wrapped) {}

    public func objectDeinited(object: Wrapped) {}

    public func variantInited(variant: Variant, content: UnsafeMutableRawPointer) {}

    public func variantDeinited(variant: Variant, content: UnsafeMutableRawPointer) {}

    public func sameDomain(handle: UnsafeRawPointer) -> Bool { true }

    public func getLibrary() -> UnsafeMutableRawPointer {
        return UnsafeMutableRawPointer(mutating: library)
    }

    public func setLibrary(_ library: UnsafeMutableRawPointer) {
        self.library = GDExtensionClassLibraryPtr(library)
    }

    public func getProcAddr() -> OpaquePointer {
        return unsafeBitCast(getProcAddrFun, to: OpaquePointer.self)
    }

    func getCurrenDomain() -> UInt8 {
        0
    }

    /// Tracks the active initialization level
    var classDBReady = false
    var pendingInitializers: [()->()] = []
}

/// The pointer to the Godot Extension Interface
public internal(set) var extensionInterface: ExtensionInterface!

public func swiftGodotShouldInitializeClass(type: AnyClass) -> Bool {
    extensionInterface.initClass(type: type)
}

/// This variable is used to trigger a reloading of the method definitions in Godot, this is only needed
/// for scenarios where SwiftGodot is being used with multiple active Godot runtimes in the same process
public var swiftGodotLibraryGeneration: UInt16 = 0

/// True when `SwiftGodotRuntime` was compiled with the `with_multi_process` trait.
#if SWIFTGODOT_WITH_MULTI_PROCESS
public let swiftGodotRuntimeIsMultiProcess = true
#else
public let swiftGodotRuntimeIsMultiProcess = false
#endif

var extensionInitCallbacks: [OpaquePointer: ((ExtensionInitializationLevel) -> Void)] = [:]
var extensionDeInitCallbacks: [OpaquePointer: ((ExtensionInitializationLevel) -> Void)] = [:]

func loadFunctions(loader: GDExtensionInterfaceGetProcAddress) {

}

///
/// This method is used to configure the extension interface for SwiftGodot to
/// operate.   It is only used when you use SwiftGodot embedded into an
/// application - as opposed to using SwiftGodot purely as an extension
///
public func setExtensionInterface(interface: ExtensionInterface) {
    extensionInterface = interface
    loadGodotInterface(unsafeBitCast(interface.getProcAddr(), to: GDExtensionInterfaceGetProcAddress.self))
}

// Extension initialization callback
func extension_initialize(userData: UnsafeMutableRawPointer?, l: GDExtensionInitializationLevel) {
    //print ("SWIFT: extension_initialize")
    guard let level = ExtensionInitializationLevel(rawValue: Int64(exactly: l.rawValue)!) else { return }
    // `userData` *is* this extension's library token (see `initializeSwiftModule`). Everything the
    // hook below registers names a class on this extension, so the token has to be this one and
    // not whichever extension happened to load first into this runtime.
    if let userData {
        extensionInterface.setLibrary(userData)
        setRegistrationLevel(level, library: userData)
    }
    if level == .core {
        // A host can start another engine in this process after an earlier one shut down. That engine has a new
        // MessageQueue and ObjectDB.
        setCanDeferRelease(true)
        let domain = extensionInterface.getCurrenDomain()
        freeLock.withLockVoid { lateReleases.removeAll { $0.domainId == domain } }
    }
    if level == .scene {
        extensionInterface.classDBReady = true
        for initializer in extensionInterface.pendingInitializers {
            initializer()
        }
        extensionInterface.pendingInitializers.removeAll()
        extensionInterface.initClasses()
    }
    if let userData, let callback = extensionInitCallbacks[OpaquePointer(userData)] {
        callback(level)
    }
    if level == .editor {
        // After the callback, so classes registered at the `.editor` level are included.
        EditorInterop.loadRegisteredClassDocumentation()
        if let userData {
            // Builds with the editor's code reach this level even when they only run the game. A class registered from
            // now on must outlast the `.scene` hook, which can still hold instances of it, as it does in exported games.
            setRegistrationLevel(.scene, library: userData)
        }
    }
}

// Extension deinitialization callback
func extension_deinitialize(userData: UnsafeMutableRawPointer?, l: GDExtensionInitializationLevel) {
    //print ("SWIFT: extension_deinitialize")
    guard let level = ExtensionInitializationLevel(rawValue: Int64(exactly: l.rawValue)!) else { return }

    // We differentiate a shutdown from an extension reload by the main loop having been freed; if it has,
    // the engine is shutting down. If it hasn't, then this is a reload and the MessageQueue will survive, remaining safe to use.
    let shuttingDown = Engine.getMainLoop() == nil
    if shuttingDown {
        // Godot is shutting down. Release what's already queued now, while this level's modules and types still
        // exist. Godot uninitializes them right after this callback, and only flushes its MessageQueue for the last
        // time after all of them. Objects can touch their module's state when released (a GDScript locks
        // `GDScriptLanguage`'s mutex), so a release left for that final flush crashes.
        releasePendingObjectsUntilEmpty()
    }
    if level == .editor {
        EditorInterop.stopLoadingClassDocumentation()
    }
    if level == .scene, !shuttingDown, extensionDeInitCallbacks.count <= 1 {
        // The last Swift extension is unloading, but the engine stays up: don't leave
        // GodotMainActor's pump connected to the tree.  A job queued later installs it again.
        GodotMainActorExecutor.shared.uninstallPump()
    }
    let key = userData.map { OpaquePointer($0) }
    if let userData, let key, let callback = extensionDeInitCallbacks[key] {
        // Same as on the way in: `unregister` hands this token straight back to Godot, which
        // dereferences it as the `GDExtension` that owns the class.
        extensionInterface.setLibrary(userData)
        setDeinitializationPhase(shuttingDown ? .shuttingDown : .unloading)
        callback(level)
        unregisterRemainingClasses(library: userData, level: level)
        setDeinitializationPhase(.none)
    }
    if shuttingDown {
        if level == .servers {
            // Godot will delete its MessageQueue next. Nothing new may be queued after this point.
            setCanDeferRelease(false)
        }
        // The callback can drop the last Swift references to objects of this level. Release them before Godot
        // uninitializes the level. At `.servers`, this also releases what other threads queued before the line above.
        releasePendingObjectsUntilEmpty()
        if level == .core {
            // Godot singletons that it deletes after the servers level dropped these.
            releaseLateReferences()
        }
    }
    if level == .core, let userData, let key, extensionDeInitCallbacks[key] != nil {
        // Last one, remove
        extensionDeInitCallbacks.removeValue(forKey: key)
        setRegistrationLevel(nil, library: userData)

        // This extension's `GDExtension` object is freed as soon as we return, so the token must
        // not outlive it. Any other extension still loaded in this runtime is a valid one to fall
        // back to; when none is, nothing is left that could legally use it anyway.
        if let survivor = extensionDeInitCallbacks.keys.first {
            extensionInterface.setLibrary(UnsafeMutableRawPointer(survivor))
        }
    }
}

/// Error types returned by Godot when invoking a method
public enum CallErrorType: Error {
    /// No error
    case ok
    case invalidMethod
    case invalidArgument
    case tooFewArguments
    case tooManyArguments
    case instanceIsNull
    case methodNotConst

    /// A new error was introduced into Godot, and the SwiftGodot bindings are out of sync
    case unknown
}

func toCallErrorType(_ godotCallError: GDExtensionCallErrorType) -> CallErrorType {
    switch godotCallError {
    case GDEXTENSION_CALL_OK:
        return .ok
    case GDEXTENSION_CALL_ERROR_INVALID_METHOD:
        return .invalidMethod
    case GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT:
        return .invalidArgument
    case GDEXTENSION_CALL_ERROR_INSTANCE_IS_NULL:
        return .instanceIsNull
    case GDEXTENSION_CALL_ERROR_METHOD_NOT_CONST:
        return .methodNotConst
    case GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:
        return .tooFewArguments
    case GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS:
        return .tooManyArguments
    default:
        return .unknown
    }
}

@_spi(SwiftGodotRuntimePrivate)
public enum ClassRegistrationInterface {
    /// Godot 4.7+: `GDExtensionClassCreationInfo6` (`CreateInstance3`, `GetVirtual2`, `FreePropertyList2`).
    case v6(GDExtensionInterfaceClassdbRegisterExtensionClass6)
    /// Godot 4.5–4.6: `GDExtensionClassCreationInfo5` (`CreateInstance2`, `GetVirtual2`, `FreePropertyList2`).
    case v5(GDExtensionInterfaceClassdbRegisterExtensionClass5)
}

@_spi(SwiftGodotRuntimePrivate)
public enum ObjectConstructionInterface {
    /// Godot 4.7+: `RefCounted` arrives with claimed ref (`count=1, count_init=0`); caller sends `NOTIFICATION_POSTINITIALIZE`.
    case v3(GDExtensionInterfaceClassdbConstructObject3)
    /// Godot 4.5–4.6: `RefCounted` arrives with unclaimed initial ref (`count=1, count_init=1`); caller sends `NOTIFICATION_POSTINITIALIZE`.
    case v2(GDExtensionInterfaceClassdbConstructObject2)
}

/// Functions exposed by GDExtension, resolved once at startup into `gi`.
///
/// This is a class rather than a struct because every engine call reads one function from `gi`.
/// When `gi` was a struct, code in other modules (all generated bindings) copied the whole struct out of the global to read it.
/// The struct about 800 bytes, plus retains of `godotVersion`'s strings, on every call. Through a class reference, a
/// read is one pointer load and one field load.
@_spi(SwiftGodotRuntimePrivate) public final class GodotInterface {
    public let  godotVersion: GodotVersion

    public let  print_error: GDExtensionInterfacePrintError
    public let  print_error_with_message: GDExtensionInterfacePrintErrorWithMessage
    public let  print_warning: GDExtensionInterfacePrintWarning
    public let  print_warning_with_message: GDExtensionInterfacePrintWarningWithMessage
    public let  print_script_error: GDExtensionInterfacePrintScriptError
    public let  print_script_error_with_message: GDExtensionInterfacePrintScriptErrorWithMessage
    public let  string_new_with_utf8_chars: GDExtensionInterfaceStringNewWithUtf8Chars
    public let  string_to_utf8_chars: GDExtensionInterfaceStringToUtf8Chars
    public let  string_name_new_with_latin1_chars: GDExtensionInterfaceStringNameNewWithLatin1Chars

    public let  get_native_struct_size: GDExtensionInterfaceGetNativeStructSize

    public let  classdb_construct_object: ObjectConstructionInterface
    public let  classdb_get_method_bind: GDExtensionInterfaceClassdbGetMethodBind
    /// Populated on Godot 4.5–4.6 only; `nil` on Godot 4.7+ (where `ClassDB.classExists` works at all levels).
    public let  classdb_get_class_tag: GDExtensionInterfaceClassdbGetClassTag?
    public let  classdb_register_extension_class: ClassRegistrationInterface
    public let  classdb_register_extension_class_signal: GDExtensionInterfaceClassdbRegisterExtensionClassSignal
    public let  classdb_register_extension_class_method: GDExtensionInterfaceClassdbRegisterExtensionClassMethod
    public let  classdb_register_extension_class_property: GDExtensionInterfaceClassdbRegisterExtensionClassProperty
    public let  classdb_register_extension_class_property_group: GDExtensionInterfaceClassdbRegisterExtensionClassPropertyGroup
    public let  classdb_register_extension_class_property_subgroup: GDExtensionInterfaceClassdbRegisterExtensionClassPropertySubgroup
    public let  classdb_register_extension_class_integer_constant: GDExtensionInterfaceClassdbRegisterExtensionClassIntegerConstant
    public let  classdb_unregister_extension_class: GDExtensionInterfaceClassdbUnregisterExtensionClass

    public let  object_set_instance: GDExtensionInterfaceObjectSetInstance
    public let  object_get_instance_binding: GDExtensionInterfaceObjectGetInstanceBinding
    public let  object_get_instance_from_id: GDExtensionInterfaceObjectGetInstanceFromId
    public let  object_get_instance_id: GDExtensionInterfaceObjectGetInstanceId
    public let  object_set_instance_binding: GDExtensionInterfaceObjectSetInstanceBinding
    public let  object_free_instance_binding: GDExtensionInterfaceObjectFreeInstanceBinding
    public let  object_get_class_name: GDExtensionInterfaceObjectGetClassName

    public let  object_method_bind_ptrcall: GDExtensionInterfaceObjectMethodBindPtrcall
    public let  object_destroy: GDExtensionInterfaceObjectDestroy
    public let  object_has_script_method: GDExtensionInterfaceObjectHasScriptMethod?
    public let  object_call_script_method: GDExtensionInterfaceObjectCallScriptMethod?

    public let  script_instance_create3: GDExtensionInterfaceScriptInstanceCreate3
    public let  placeholder_script_instance_create: GDExtensionInterfacePlaceHolderScriptInstanceCreate
    public let  placeholder_script_instance_update: GDExtensionInterfacePlaceHolderScriptInstanceUpdate

    // @convention(c) (GDExtensionMethodBindPtr?, GDExtensionObjectPtr?, UnsafePointer<GDExtensionConstTypePtr?>?, GDExtensionTypePtr?) -> Void
    @inline(__always)
    internal func object_method_bind_ptrcall_v(
        _ method: GDExtensionMethodBindPtr?,
        _ object: GDExtensionObjectPtr?,
        _ result: GDExtensionTypePtr?,
        _ _args: UnsafeMutableRawPointer?...
    ) {
        object_method_bind_ptrcall(method, object, unsafeBitCast(_args, to: [UnsafeRawPointer?].self), result)
    }

    public let  global_get_singleton: GDExtensionInterfaceGlobalGetSingleton
    public let  ref_get_object: GDExtensionInterfaceRefGetObject
    public let  ref_set_object: GDExtensionInterfaceRefSetObject
    public let  object_method_bind_call: GDExtensionInterfaceObjectMethodBindCall

    // @convention(c) (GDExtensionMethodBindPtr?, GDExtensionObjectPtr?, UnsafePointer<GDExtensionConstVariantPtr?>?, GDExtensionInt, GDExtensionUninitializedVariantPtr?, UnsafeMutablePointer<GDExtensionCallError>?) -> Void
    @inline(__always)
    internal func object_method_bind_call_v(
        _ method: GDExtensionMethodBindPtr?,
        _ object: GDExtensionObjectPtr?,
        _ result: GDExtensionUninitializedVariantPtr?,
        _ error: UnsafeMutablePointer<GDExtensionCallError>?,
        _ _args: UnsafeMutableRawPointer?...
    ) {
        object_method_bind_call(method, object, unsafeBitCast(_args, to: [UnsafeRawPointer?].self), GDExtensionInt(_args.count), result, error)
    }

    public let  variant_new_nil: GDExtensionInterfaceVariantNewNil

    public let  variant_new_copy: @convention(c) (
        /* pDstVariant */ UnsafeMutableRawPointer?,
        /* pSrcVariant */UnsafeRawPointer?
    ) -> Void
    
    let variant_evaluate: GDExtensionInterfaceVariantEvaluate
    let variant_hash: GDExtensionInterfaceVariantHash

    public let  variant_destroy: @convention(c) (
        /* pDstVariant */ UnsafeMutableRawPointer?
    ) -> Void
    
    public let  variant_get: GDExtensionInterfaceVariantGet
    public let  variant_set: GDExtensionInterfaceVariantSet
    public let  variant_get_type: GDExtensionInterfaceVariantGetType
    public let  variant_get_type_name: GDExtensionInterfaceVariantGetTypeName
    public let  variant_stringify: GDExtensionInterfaceVariantStringify
    public let  variant_call: GDExtensionInterfaceVariantCall
    public let  variant_call_static: GDExtensionInterfaceVariantCallStatic
    public let  variant_get_indexed: GDExtensionInterfaceVariantGetIndexed
    public let  variant_set_indexed: GDExtensionInterfaceVariantSetIndexed
    public let  variant_construct: GDExtensionInterfaceVariantConstruct
    public let  variant_get_ptr_constructor: GDExtensionInterfaceVariantGetPtrConstructor
    public let  variant_get_ptr_builtin_method: GDExtensionInterfaceVariantGetPtrBuiltinMethod
    public let  variant_get_ptr_operator_evaluator: GDExtensionInterfaceVariantGetPtrOperatorEvaluator
    public let  variant_get_ptr_utility_function: GDExtensionInterfaceVariantGetPtrUtilityFunction
    public let  variant_get_ptr_destructor: GDExtensionInterfaceVariantGetPtrDestructor
    public let  variant_get_ptr_indexed_getter: GDExtensionInterfaceVariantGetPtrIndexedGetter
    public let  variant_get_ptr_indexed_setter: GDExtensionInterfaceVariantGetPtrIndexedSetter
    public let  variant_get_ptr_keyed_checker: GDExtensionInterfaceVariantGetPtrKeyedChecker
    public let  variant_get_ptr_keyed_getter: GDExtensionInterfaceVariantGetPtrKeyedGetter
    public let  variant_get_ptr_keyed_setter: GDExtensionInterfaceVariantGetPtrKeyedSetter
    public let  variant_get_named: GDExtensionInterfaceVariantGetNamed
    public let  get_variant_from_type_constructor: GDExtensionInterfaceGetVariantFromTypeConstructor
    public let  get_variant_to_type_constructor: GDExtensionInterfaceGetVariantToTypeConstructor

    public let  array_operator_index: GDExtensionInterfaceArrayOperatorIndex
    public let  array_set_typed: GDExtensionInterfaceArraySetTyped

    public let  packed_string_array_operator_index: GDExtensionInterfacePackedStringArrayOperatorIndex
    public let  packed_string_array_operator_index_const: GDExtensionInterfacePackedStringArrayOperatorIndexConst
    public let  packed_byte_array_operator_index: GDExtensionInterfacePackedByteArrayOperatorIndex
    public let  packed_byte_array_operator_index_const: GDExtensionInterfacePackedByteArrayOperatorIndexConst
    public let  packed_color_array_operator_index: GDExtensionInterfacePackedColorArrayOperatorIndex
    public let  packed_color_array_operator_index_const: GDExtensionInterfacePackedColorArrayOperatorIndexConst
    public let  packed_float32_array_operator_index: GDExtensionInterfacePackedFloat32ArrayOperatorIndex
    public let  packed_float32_array_operator_index_const: GDExtensionInterfacePackedFloat32ArrayOperatorIndexConst
    public let  packed_float64_array_operator_index: GDExtensionInterfacePackedFloat64ArrayOperatorIndex
    public let  packed_float64_array_operator_index_const: GDExtensionInterfacePackedFloat64ArrayOperatorIndexConst
    public let  packed_int32_array_operator_index: GDExtensionInterfacePackedInt32ArrayOperatorIndex
    public let  packed_int32_array_operator_index_const: GDExtensionInterfacePackedInt32ArrayOperatorIndexConst
    public let  packed_int64_array_operator_index: GDExtensionInterfacePackedInt64ArrayOperatorIndex
    public let  packed_int64_array_operator_index_const: GDExtensionInterfacePackedInt64ArrayOperatorIndexConst
    public let  packed_vector2_array_operator_index: GDExtensionInterfacePackedVector2ArrayOperatorIndex
    public let  packed_vector2_array_operator_index_const: GDExtensionInterfacePackedVector2ArrayOperatorIndexConst
    public let  packed_vector3_array_operator_index: GDExtensionInterfacePackedVector3ArrayOperatorIndex
    public let  packed_vector3_array_operator_index_const: GDExtensionInterfacePackedVector3ArrayOperatorIndexConst
    public let  packed_vector4_array_operator_index: GDExtensionInterfacePackedVector4ArrayOperatorIndex?
    public let  packed_vector4_array_operator_index_const: GDExtensionInterfacePackedVector4ArrayOperatorIndexConst?

    public let  callable_custom_create2: GDExtensionInterfaceCallableCustomCreate2

    public let  editor_add_plugin: GDExtensionInterfaceEditorAddPlugin
    public let  editor_remove_plugin: GDExtensionInterfaceEditorRemovePlugin

    public let get_library_path: GDExtensionInterfaceGetLibraryPath
    public let editor_help_load_xml_from_utf8_chars: GDExtensionsInterfaceEditorHelpLoadXmlFromUtf8Chars?
    public let editor_help_load_xml_from_utf8_chars_and_len: GDExtensionsInterfaceEditorHelpLoadXmlFromUtf8CharsAndLen?
    /// Godot 4.5 and later.
    public let register_main_loop_callbacks: GDExtensionInterfaceRegisterMainLoopCallbacks?

    /// Gives us the memberwise initializer a struct would've gotten. Called by `resolveGodotInterface`
    init(
        godotVersion: GodotVersion,
        print_error: GDExtensionInterfacePrintError,
        print_error_with_message: GDExtensionInterfacePrintErrorWithMessage,
        print_warning: GDExtensionInterfacePrintWarning,
        print_warning_with_message: GDExtensionInterfacePrintWarningWithMessage,
        print_script_error: GDExtensionInterfacePrintScriptError,
        print_script_error_with_message: GDExtensionInterfacePrintScriptErrorWithMessage,
        string_new_with_utf8_chars: GDExtensionInterfaceStringNewWithUtf8Chars,
        string_to_utf8_chars: GDExtensionInterfaceStringToUtf8Chars,
        string_name_new_with_latin1_chars: GDExtensionInterfaceStringNameNewWithLatin1Chars,
        get_native_struct_size: GDExtensionInterfaceGetNativeStructSize,
        classdb_construct_object: ObjectConstructionInterface,
        classdb_get_method_bind: GDExtensionInterfaceClassdbGetMethodBind,
        classdb_get_class_tag: GDExtensionInterfaceClassdbGetClassTag?,
        classdb_register_extension_class: ClassRegistrationInterface,
        classdb_register_extension_class_signal: GDExtensionInterfaceClassdbRegisterExtensionClassSignal,
        classdb_register_extension_class_method: GDExtensionInterfaceClassdbRegisterExtensionClassMethod,
        classdb_register_extension_class_property: GDExtensionInterfaceClassdbRegisterExtensionClassProperty,
        classdb_register_extension_class_property_group: GDExtensionInterfaceClassdbRegisterExtensionClassPropertyGroup,
        classdb_register_extension_class_property_subgroup: GDExtensionInterfaceClassdbRegisterExtensionClassPropertySubgroup,
        classdb_register_extension_class_integer_constant: GDExtensionInterfaceClassdbRegisterExtensionClassIntegerConstant,
        classdb_unregister_extension_class: GDExtensionInterfaceClassdbUnregisterExtensionClass,
        object_set_instance: GDExtensionInterfaceObjectSetInstance,
        object_get_instance_binding: GDExtensionInterfaceObjectGetInstanceBinding,
        object_get_instance_from_id: GDExtensionInterfaceObjectGetInstanceFromId,
        object_get_instance_id: GDExtensionInterfaceObjectGetInstanceId,
        object_set_instance_binding: GDExtensionInterfaceObjectSetInstanceBinding,
        object_free_instance_binding: GDExtensionInterfaceObjectFreeInstanceBinding,
        object_get_class_name: GDExtensionInterfaceObjectGetClassName,
        object_method_bind_ptrcall: GDExtensionInterfaceObjectMethodBindPtrcall,
        object_destroy: GDExtensionInterfaceObjectDestroy,
        object_has_script_method: GDExtensionInterfaceObjectHasScriptMethod?,
        object_call_script_method: GDExtensionInterfaceObjectCallScriptMethod?,
        script_instance_create3: GDExtensionInterfaceScriptInstanceCreate3,
        placeholder_script_instance_create: GDExtensionInterfacePlaceHolderScriptInstanceCreate,
        placeholder_script_instance_update: GDExtensionInterfacePlaceHolderScriptInstanceUpdate,
        global_get_singleton: GDExtensionInterfaceGlobalGetSingleton,
        ref_get_object: GDExtensionInterfaceRefGetObject,
        ref_set_object: GDExtensionInterfaceRefSetObject,
        object_method_bind_call: GDExtensionInterfaceObjectMethodBindCall,
        variant_new_nil: GDExtensionInterfaceVariantNewNil,
        variant_new_copy: @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?) -> Void,
        variant_evaluate: GDExtensionInterfaceVariantEvaluate,
        variant_hash: GDExtensionInterfaceVariantHash,
        variant_destroy: @convention(c) (UnsafeMutableRawPointer?) -> Void,
        variant_get: GDExtensionInterfaceVariantGet,
        variant_set: GDExtensionInterfaceVariantSet,
        variant_get_type: GDExtensionInterfaceVariantGetType,
        variant_get_type_name: GDExtensionInterfaceVariantGetTypeName,
        variant_stringify: GDExtensionInterfaceVariantStringify,
        variant_call: GDExtensionInterfaceVariantCall,
        variant_call_static: GDExtensionInterfaceVariantCallStatic,
        variant_get_indexed: GDExtensionInterfaceVariantGetIndexed,
        variant_set_indexed: GDExtensionInterfaceVariantSetIndexed,
        variant_construct: GDExtensionInterfaceVariantConstruct,
        variant_get_ptr_constructor: GDExtensionInterfaceVariantGetPtrConstructor,
        variant_get_ptr_builtin_method: GDExtensionInterfaceVariantGetPtrBuiltinMethod,
        variant_get_ptr_operator_evaluator: GDExtensionInterfaceVariantGetPtrOperatorEvaluator,
        variant_get_ptr_utility_function: GDExtensionInterfaceVariantGetPtrUtilityFunction,
        variant_get_ptr_destructor: GDExtensionInterfaceVariantGetPtrDestructor,
        variant_get_ptr_indexed_getter: GDExtensionInterfaceVariantGetPtrIndexedGetter,
        variant_get_ptr_indexed_setter: GDExtensionInterfaceVariantGetPtrIndexedSetter,
        variant_get_ptr_keyed_checker: GDExtensionInterfaceVariantGetPtrKeyedChecker,
        variant_get_ptr_keyed_getter: GDExtensionInterfaceVariantGetPtrKeyedGetter,
        variant_get_ptr_keyed_setter: GDExtensionInterfaceVariantGetPtrKeyedSetter,
        variant_get_named: GDExtensionInterfaceVariantGetNamed,
        get_variant_from_type_constructor: GDExtensionInterfaceGetVariantFromTypeConstructor,
        get_variant_to_type_constructor: GDExtensionInterfaceGetVariantToTypeConstructor,
        array_operator_index: GDExtensionInterfaceArrayOperatorIndex,
        array_set_typed: GDExtensionInterfaceArraySetTyped,
        packed_string_array_operator_index: GDExtensionInterfacePackedStringArrayOperatorIndex,
        packed_string_array_operator_index_const: GDExtensionInterfacePackedStringArrayOperatorIndexConst,
        packed_byte_array_operator_index: GDExtensionInterfacePackedByteArrayOperatorIndex,
        packed_byte_array_operator_index_const: GDExtensionInterfacePackedByteArrayOperatorIndexConst,
        packed_color_array_operator_index: GDExtensionInterfacePackedColorArrayOperatorIndex,
        packed_color_array_operator_index_const: GDExtensionInterfacePackedColorArrayOperatorIndexConst,
        packed_float32_array_operator_index: GDExtensionInterfacePackedFloat32ArrayOperatorIndex,
        packed_float32_array_operator_index_const: GDExtensionInterfacePackedFloat32ArrayOperatorIndexConst,
        packed_float64_array_operator_index: GDExtensionInterfacePackedFloat64ArrayOperatorIndex,
        packed_float64_array_operator_index_const: GDExtensionInterfacePackedFloat64ArrayOperatorIndexConst,
        packed_int32_array_operator_index: GDExtensionInterfacePackedInt32ArrayOperatorIndex,
        packed_int32_array_operator_index_const: GDExtensionInterfacePackedInt32ArrayOperatorIndexConst,
        packed_int64_array_operator_index: GDExtensionInterfacePackedInt64ArrayOperatorIndex,
        packed_int64_array_operator_index_const: GDExtensionInterfacePackedInt64ArrayOperatorIndexConst,
        packed_vector2_array_operator_index: GDExtensionInterfacePackedVector2ArrayOperatorIndex,
        packed_vector2_array_operator_index_const: GDExtensionInterfacePackedVector2ArrayOperatorIndexConst,
        packed_vector3_array_operator_index: GDExtensionInterfacePackedVector3ArrayOperatorIndex,
        packed_vector3_array_operator_index_const: GDExtensionInterfacePackedVector3ArrayOperatorIndexConst,
        packed_vector4_array_operator_index: GDExtensionInterfacePackedVector4ArrayOperatorIndex?,
        packed_vector4_array_operator_index_const: GDExtensionInterfacePackedVector4ArrayOperatorIndexConst?,
        callable_custom_create2: GDExtensionInterfaceCallableCustomCreate2,
        editor_add_plugin: GDExtensionInterfaceEditorAddPlugin,
        editor_remove_plugin: GDExtensionInterfaceEditorRemovePlugin,
        get_library_path: GDExtensionInterfaceGetLibraryPath,
        editor_help_load_xml_from_utf8_chars: GDExtensionsInterfaceEditorHelpLoadXmlFromUtf8Chars?,
        editor_help_load_xml_from_utf8_chars_and_len: GDExtensionsInterfaceEditorHelpLoadXmlFromUtf8CharsAndLen?,
        register_main_loop_callbacks: GDExtensionInterfaceRegisterMainLoopCallbacks?
    ) {
        self.godotVersion = godotVersion
        self.print_error = print_error
        self.print_error_with_message = print_error_with_message
        self.print_warning = print_warning
        self.print_warning_with_message = print_warning_with_message
        self.print_script_error = print_script_error
        self.print_script_error_with_message = print_script_error_with_message
        self.string_new_with_utf8_chars = string_new_with_utf8_chars
        self.string_to_utf8_chars = string_to_utf8_chars
        self.string_name_new_with_latin1_chars = string_name_new_with_latin1_chars
        self.get_native_struct_size = get_native_struct_size
        self.classdb_construct_object = classdb_construct_object
        self.classdb_get_method_bind = classdb_get_method_bind
        self.classdb_get_class_tag = classdb_get_class_tag
        self.classdb_register_extension_class = classdb_register_extension_class
        self.classdb_register_extension_class_signal = classdb_register_extension_class_signal
        self.classdb_register_extension_class_method = classdb_register_extension_class_method
        self.classdb_register_extension_class_property = classdb_register_extension_class_property
        self.classdb_register_extension_class_property_group = classdb_register_extension_class_property_group
        self.classdb_register_extension_class_property_subgroup = classdb_register_extension_class_property_subgroup
        self.classdb_register_extension_class_integer_constant = classdb_register_extension_class_integer_constant
        self.classdb_unregister_extension_class = classdb_unregister_extension_class
        self.object_set_instance = object_set_instance
        self.object_get_instance_binding = object_get_instance_binding
        self.object_get_instance_from_id = object_get_instance_from_id
        self.object_get_instance_id = object_get_instance_id
        self.object_set_instance_binding = object_set_instance_binding
        self.object_free_instance_binding = object_free_instance_binding
        self.object_get_class_name = object_get_class_name
        self.object_method_bind_ptrcall = object_method_bind_ptrcall
        self.object_destroy = object_destroy
        self.object_has_script_method = object_has_script_method
        self.object_call_script_method = object_call_script_method
        self.script_instance_create3 = script_instance_create3
        self.placeholder_script_instance_create = placeholder_script_instance_create
        self.placeholder_script_instance_update = placeholder_script_instance_update
        self.global_get_singleton = global_get_singleton
        self.ref_get_object = ref_get_object
        self.ref_set_object = ref_set_object
        self.object_method_bind_call = object_method_bind_call
        self.variant_new_nil = variant_new_nil
        self.variant_new_copy = variant_new_copy
        self.variant_evaluate = variant_evaluate
        self.variant_hash = variant_hash
        self.variant_destroy = variant_destroy
        self.variant_get = variant_get
        self.variant_set = variant_set
        self.variant_get_type = variant_get_type
        self.variant_get_type_name = variant_get_type_name
        self.variant_stringify = variant_stringify
        self.variant_call = variant_call
        self.variant_call_static = variant_call_static
        self.variant_get_indexed = variant_get_indexed
        self.variant_set_indexed = variant_set_indexed
        self.variant_construct = variant_construct
        self.variant_get_ptr_constructor = variant_get_ptr_constructor
        self.variant_get_ptr_builtin_method = variant_get_ptr_builtin_method
        self.variant_get_ptr_operator_evaluator = variant_get_ptr_operator_evaluator
        self.variant_get_ptr_utility_function = variant_get_ptr_utility_function
        self.variant_get_ptr_destructor = variant_get_ptr_destructor
        self.variant_get_ptr_indexed_getter = variant_get_ptr_indexed_getter
        self.variant_get_ptr_indexed_setter = variant_get_ptr_indexed_setter
        self.variant_get_ptr_keyed_checker = variant_get_ptr_keyed_checker
        self.variant_get_ptr_keyed_getter = variant_get_ptr_keyed_getter
        self.variant_get_ptr_keyed_setter = variant_get_ptr_keyed_setter
        self.variant_get_named = variant_get_named
        self.get_variant_from_type_constructor = get_variant_from_type_constructor
        self.get_variant_to_type_constructor = get_variant_to_type_constructor
        self.array_operator_index = array_operator_index
        self.array_set_typed = array_set_typed
        self.packed_string_array_operator_index = packed_string_array_operator_index
        self.packed_string_array_operator_index_const = packed_string_array_operator_index_const
        self.packed_byte_array_operator_index = packed_byte_array_operator_index
        self.packed_byte_array_operator_index_const = packed_byte_array_operator_index_const
        self.packed_color_array_operator_index = packed_color_array_operator_index
        self.packed_color_array_operator_index_const = packed_color_array_operator_index_const
        self.packed_float32_array_operator_index = packed_float32_array_operator_index
        self.packed_float32_array_operator_index_const = packed_float32_array_operator_index_const
        self.packed_float64_array_operator_index = packed_float64_array_operator_index
        self.packed_float64_array_operator_index_const = packed_float64_array_operator_index_const
        self.packed_int32_array_operator_index = packed_int32_array_operator_index
        self.packed_int32_array_operator_index_const = packed_int32_array_operator_index_const
        self.packed_int64_array_operator_index = packed_int64_array_operator_index
        self.packed_int64_array_operator_index_const = packed_int64_array_operator_index_const
        self.packed_vector2_array_operator_index = packed_vector2_array_operator_index
        self.packed_vector2_array_operator_index_const = packed_vector2_array_operator_index_const
        self.packed_vector3_array_operator_index = packed_vector3_array_operator_index
        self.packed_vector3_array_operator_index_const = packed_vector3_array_operator_index_const
        self.packed_vector4_array_operator_index = packed_vector4_array_operator_index
        self.packed_vector4_array_operator_index_const = packed_vector4_array_operator_index_const
        self.callable_custom_create2 = callable_custom_create2
        self.editor_add_plugin = editor_add_plugin
        self.editor_remove_plugin = editor_remove_plugin
        self.get_library_path = get_library_path
        self.editor_help_load_xml_from_utf8_chars = editor_help_load_xml_from_utf8_chars
        self.editor_help_load_xml_from_utf8_chars_and_len = editor_help_load_xml_from_utf8_chars_and_len
        self.register_main_loop_callbacks = register_main_loop_callbacks
    }
}

/// Set once by `loadGodotInterface` before any engine call. After that it's only ever read so reads skip the
/// dynamic exclusivity check.
@exclusivity(unchecked)
@_spi(SwiftGodotRuntimePrivate) public var gi: GodotInterface!

@_spi(SwiftGodotRuntimePrivate)
public enum GodotInterfaceLoadError: Error, Equatable, CustomStringConvertible {
    case missingVersionFunction
    case missingClassRegistrationFunction
    case missingObjectConstructionFunction
    case missingFunction(String)

    public var description: String {
        switch self {
        case .missingVersionFunction:
            return "Can not load get_godot_version2 from Godot's interface (Godot 4.5+ is required)"
        case .missingClassRegistrationFunction:
            return "Can not load classdb_register_extension_class6 or 5 from Godot's interface (Godot 4.5+ is required)"
        case .missingObjectConstructionFunction:
            return "Can not load classdb_construct_object3 or 2 from Godot's interface (Godot 4.5+ is required)"
        case .missingFunction(let name):
            return "Can not load method \(name) from Godot's interface"
        }
    }
}

/// Resolves Godot's GDExtension interface table using a caller-supplied lookup closure,
/// without mutating global runtime state.
@_spi(SwiftGodotRuntimePrivate)
public func resolveGodotInterface(
    lookup: (String) -> UnsafeRawPointer?,
    readVersion2: (UnsafeRawPointer) -> GodotVersion
) throws -> GodotInterface {
    func load<T>(_ name: String) throws -> T {
        guard let rawPtr = lookup(name) else {
            throw GodotInterfaceLoadError.missingFunction(name)
        }
        return unsafeBitCast(rawPtr, to: T.self)
    }

    func loadOptional<T>(_ name: String) -> T? {
        guard let rawPtr = lookup(name) else {
            return nil
        }
        return unsafeBitCast(rawPtr, to: T.self)
    }

    // Godot 4.5 added this function, so its absence also identifies an engine that is too old.
    guard let versionPtr = lookup("get_godot_version2") else {
        throw GodotInterfaceLoadError.missingVersionFunction
    }
    let godotVersion = readVersion2(versionPtr)

    // On Godot 4.5–4.6, ClassDB is not registered at the `.core` initialization level, so
    // `register` requires `classdb_get_class_tag`. On 4.7+, `ClassDB.classExists` is available
    // at all levels and we avoid even probing the deprecated symbol.
    let classdbGetClassTag: GDExtensionInterfaceClassdbGetClassTag? =
        godotVersion < .v4_7 ? try load("classdb_get_class_tag") : nil

    let classRegistration: ClassRegistrationInterface
    if godotVersion >= .v4_7,
       let fn: GDExtensionInterfaceClassdbRegisterExtensionClass6 = loadOptional("classdb_register_extension_class6") {
        classRegistration = .v6(fn)
    } else if let fn: GDExtensionInterfaceClassdbRegisterExtensionClass5 = loadOptional("classdb_register_extension_class5") {
        classRegistration = .v5(fn)
    } else {
        throw GodotInterfaceLoadError.missingClassRegistrationFunction
    }

    let objectConstruction: ObjectConstructionInterface
    if godotVersion >= .v4_7,
       let fn: GDExtensionInterfaceClassdbConstructObject3 = loadOptional("classdb_construct_object3") {
        objectConstruction = .v3(fn)
    } else if let fn: GDExtensionInterfaceClassdbConstructObject2 = loadOptional("classdb_construct_object2") {
        objectConstruction = .v2(fn)
    } else {
        throw GodotInterfaceLoadError.missingObjectConstructionFunction
    }

    return GodotInterface(
        godotVersion: godotVersion,

        print_error: try load("print_error"),
        print_error_with_message: try load("print_error_with_message"),
        print_warning: try load("print_warning"),
        print_warning_with_message: try load("print_warning_with_message"),
        print_script_error: try load("print_script_error"),
        print_script_error_with_message: try load("print_script_error_with_message"),

        string_new_with_utf8_chars: try load("string_new_with_utf8_chars"),
        string_to_utf8_chars: try load("string_to_utf8_chars"),
        string_name_new_with_latin1_chars: try load("string_name_new_with_latin1_chars"),

        get_native_struct_size: try load("get_native_struct_size"),

        classdb_construct_object: objectConstruction,
        classdb_get_method_bind: try load("classdb_get_method_bind"),
        classdb_get_class_tag: classdbGetClassTag,

        classdb_register_extension_class: classRegistration,
        classdb_register_extension_class_signal: try load("classdb_register_extension_class_signal"),
        classdb_register_extension_class_method: try load("classdb_register_extension_class_method"),
        classdb_register_extension_class_property: try load("classdb_register_extension_class_property"),
        classdb_register_extension_class_property_group: try load("classdb_register_extension_class_property_group"),
        classdb_register_extension_class_property_subgroup: try load("classdb_register_extension_class_property_subgroup"),
        classdb_register_extension_class_integer_constant: try load("classdb_register_extension_class_integer_constant"),
        classdb_unregister_extension_class: try load("classdb_unregister_extension_class"),

        object_set_instance: try load("object_set_instance"),
        object_get_instance_binding: try load("object_get_instance_binding"),
        object_get_instance_from_id: try load("object_get_instance_from_id"),
        object_get_instance_id: try load("object_get_instance_id"),
        object_set_instance_binding: try load("object_set_instance_binding"),
        object_free_instance_binding: try load("object_free_instance_binding"),
        object_get_class_name: try load("object_get_class_name"),
        object_method_bind_ptrcall: try load("object_method_bind_ptrcall"),
        object_destroy: try load("object_destroy"),

        object_has_script_method: loadOptional("object_has_script_method"),
        object_call_script_method: loadOptional("object_call_script_method"),

        script_instance_create3: try load("script_instance_create3"),
        placeholder_script_instance_create: try load("placeholder_script_instance_create"),
        placeholder_script_instance_update: try load("placeholder_script_instance_update"),

        global_get_singleton: try load("global_get_singleton"),
        ref_get_object: try load("ref_get_object"),
        ref_set_object: try load("ref_set_object"),
        object_method_bind_call: try load("object_method_bind_call"),

        variant_new_nil: try load("variant_new_nil"),
        variant_new_copy: try load("variant_new_copy"),
        variant_evaluate: try load("variant_evaluate"),
        variant_hash: try load("variant_hash"),
        variant_destroy: try load("variant_destroy"),
        variant_get: try load("variant_get"),
        variant_set: try load("variant_set"),
        variant_get_type: try load("variant_get_type"),
        variant_get_type_name: try load("variant_get_type_name"),
        variant_stringify: try load("variant_stringify"),
        variant_call: try load("variant_call"),
        variant_call_static: try load("variant_call_static"),
        variant_get_indexed: try load("variant_get_indexed"),
        variant_set_indexed: try load("variant_set_indexed"),
        variant_construct: try load("variant_construct"),
        variant_get_ptr_constructor: try load("variant_get_ptr_constructor"),
        variant_get_ptr_builtin_method: try load("variant_get_ptr_builtin_method"),
        variant_get_ptr_operator_evaluator: try load("variant_get_ptr_operator_evaluator"),
        variant_get_ptr_utility_function: try load("variant_get_ptr_utility_function"),
        variant_get_ptr_destructor: try load("variant_get_ptr_destructor"),
        variant_get_ptr_indexed_getter: try load("variant_get_ptr_indexed_getter"),
        variant_get_ptr_indexed_setter: try load("variant_get_ptr_indexed_setter"),
        variant_get_ptr_keyed_checker: try load("variant_get_ptr_keyed_checker"),
        variant_get_ptr_keyed_getter: try load("variant_get_ptr_keyed_getter"),
        variant_get_ptr_keyed_setter: try load("variant_get_ptr_keyed_setter"),
        variant_get_named: try load("variant_get_named"),
        get_variant_from_type_constructor: try load("get_variant_from_type_constructor"),
        get_variant_to_type_constructor: try load("get_variant_to_type_constructor"),
        array_operator_index: try load("array_operator_index"),
        array_set_typed: try load("array_set_typed"),

        packed_string_array_operator_index: try load("packed_string_array_operator_index"),
        packed_string_array_operator_index_const: try load("packed_string_array_operator_index_const"),
        packed_byte_array_operator_index: try load("packed_byte_array_operator_index"),
        packed_byte_array_operator_index_const: try load("packed_byte_array_operator_index_const"),
        packed_color_array_operator_index: try load("packed_color_array_operator_index"),
        packed_color_array_operator_index_const: try load("packed_color_array_operator_index_const"),
        packed_float32_array_operator_index: try load("packed_float32_array_operator_index"),
        packed_float32_array_operator_index_const: try load("packed_float32_array_operator_index_const"),
        packed_float64_array_operator_index: try load("packed_float64_array_operator_index"),
        packed_float64_array_operator_index_const: try load("packed_float64_array_operator_index_const"),
        packed_int32_array_operator_index: try load("packed_int32_array_operator_index"),
        packed_int32_array_operator_index_const: try load("packed_int32_array_operator_index_const"),
        packed_int64_array_operator_index: try load("packed_int64_array_operator_index"),
        packed_int64_array_operator_index_const: try load("packed_int64_array_operator_index_const"),
        packed_vector2_array_operator_index: try load("packed_vector2_array_operator_index"),
        packed_vector2_array_operator_index_const: try load("packed_vector2_array_operator_index_const"),
        packed_vector3_array_operator_index: try load("packed_vector3_array_operator_index"),
        packed_vector3_array_operator_index_const: try load("packed_vector3_array_operator_index_const"),
        packed_vector4_array_operator_index: loadOptional("packed_vector4_array_operator_index"),
        packed_vector4_array_operator_index_const: loadOptional("packed_vector4_array_operator_index_const"),

        callable_custom_create2: try load("callable_custom_create2"),
        editor_add_plugin: try load("editor_add_plugin"),
        editor_remove_plugin: try load("editor_remove_plugin"),

        get_library_path: try load("get_library_path"),
        editor_help_load_xml_from_utf8_chars: loadOptional("editor_help_load_xml_from_utf8_chars"),
        editor_help_load_xml_from_utf8_chars_and_len: loadOptional("editor_help_load_xml_from_utf8_chars_and_len"),
        register_main_loop_callbacks: loadOptional("register_main_loop_callbacks")
    )
}

func loadGodotInterface(_ godotGetProcAddrPtr: GDExtensionInterfaceGetProcAddress) {
    do {
        gi = try resolveGodotInterface(
            lookup: { name in
                guard let rawPtr = godotGetProcAddrPtr(name) else {
                    return nil
                }
                return unsafeBitCast(rawPtr, to: UnsafeRawPointer.self)
            },
            readVersion2: { ptr in
                let fn = unsafeBitCast(ptr, to: GDExtensionInterfaceGetGodotVersion2.self)
                var raw = GDExtensionGodotVersion2()
                fn(&raw)
                return GodotVersion(raw)
            }
        )
    } catch {
        fatalError(String(describing: error))
    }
}

///
/// For use in extensions created for a Godot project
///
/// Call this function from your declared Swift entry point passing the three
/// pointers that you receive from Godot and passing a method that will
/// be invoked during the various stages of the initialization.
///
/// This routine takes OpaquePointers to help you simplify the declaration of
/// your Swift entry point, which can look like this:
///
/// ```
/// @cdecl("swift_entry_point")
/// public func swift_entry_point (i: OpaquePointer?, l: OpaquePointer?, e: OpaquePointer?) -> UInt8 {
///     guard let iface, let lib, let ext else {
///         return 0
///     }
///     initializeSwiftModule (iface, lib, ext, initHook: myInit, deInitHook: myDeinit)
///     return 1
/// }
///
/// func myInit (level: ExtensionInitializationLevel) {
///    if level == .scene {
///       registerType (MySpinningCube.self)
///    }
/// }
///
/// func myDeInit (level: ExtensionInitializationLevel) {
///     if level == .scene {
///         print ("Deinitialized")
///     }
/// }
/// ```
/// - Parameters:
///  - godotGetProcAddrPtr: the first parameter you got on your entry point, it points to the API in Godot to request pointers to the engine functions.
///  - libraryPtr: the second parameter you entry point gets, it is of type GDExtensionClassLibraryPtr
///  - extensionPtr: the third parameter you get, it is of type GDExtensionInitialization and it is filled with our callbacks
///  - initHook: this method is invoked repeatedly during the various stages of the extension
///  initialization
///  - deInitHook: this method is invoked repeatedly when various stages of the extension are wrapped up
///  - minimumInitializationLevel: How early does this extension need to be activated? The default "scene" level should be sufficient for most cases,
///    but if your Extension is only an Editor tool you could set this higher to .tool. If you need to extend base functionality set .core or .server.
public func initializeSwiftModule(
    _ godotGetProcAddrPtr: OpaquePointer,
    _ libraryPtr: OpaquePointer,
    _ extensionPtr: OpaquePointer,
    initHook: @escaping (ExtensionInitializationLevel) -> (),
    deInitHook: @escaping (ExtensionInitializationLevel) -> (),
    minimumInitializationLevel: ExtensionInitializationLevel = .scene
) {
    let getProcAddrFun = unsafeBitCast(godotGetProcAddrPtr, to: GDExtensionInterfaceGetProcAddress.self)
    loadGodotInterface(getProcAddrFun)

    // For now, we will only initialize the library once, so all of the SwiftGodot
    // modules are bundled together.   This is not optimal, see this bug
    // with a description of what we should be doing:
    // https://github.com/migueldeicaza/SwiftGodot/issues/72
    if extensionInterface == nil {
        extensionInterface = LibGodotExtensionInterface(library: GDExtensionClassLibraryPtr(libraryPtr), getProcAddrFun: getProcAddrFun)
        #if os(Windows)
        // Prevent the Windows loader-lock deadlock when Godot unloads the extension
        // on shutdown (see pinSwiftRuntimeModules). Done once, on first init.
        pinSwiftRuntimeModules()
        #endif
    } else {
        // Reached on every load after the first: another Swift extension in the same process, or
        // this one coming back after an unload (Godot's in-place `reload_extension` keeps the same
        // `GDExtension` object, a full unload/load pair does not). The interface is a global in a
        // dylib the loader does not unload, so without this it would keep serving the first load's
        // token, long freed - and the next `unregister` would hand that to Godot to dereference.
        extensionInterface.setLibrary(UnsafeMutableRawPointer(libraryPtr))
    }
    extensionInitCallbacks[libraryPtr] = initHook
    extensionDeInitCallbacks[libraryPtr] = deInitHook
    // Lets GodotMainActor start draining as soon as the engine is up, and run down its tasks
    // while the engine still is, at shutdown.
    prepareGodotMainActor(library: UnsafeMutableRawPointer(libraryPtr))
    let initialization = UnsafeMutablePointer<GDExtensionInitialization>(extensionPtr)
    initialization.pointee.deinitialize = extension_deinitialize
    initialization.pointee.initialize = extension_initialize
    #if os(Windows)
        typealias RawType = Int32
    #else
        typealias RawType = UInt32
    #endif
    initialization.pointee.minimum_initialization_level = GDExtensionInitializationLevel(RawType(minimumInitializationLevel.rawValue))
    initialization.pointee.userdata = UnsafeMutableRawPointer(libraryPtr)
}

/*
 Cannot assign value of type 'UnsafePointer<GDExtensionInterfaceVariantGetPtrConstructor>'  to type 'GDExtensionInterfaceVariantGetPtrConstructor'

 (aka '@convention(c) (GDExtensionVariantType, Int32) -> Optional<@convention(c) (Optional<UnsafeMutableRawPointer>, Optional<UnsafePointer<Optional<UnsafeRawPointer>>>) -> ()>')
 */

func withArgPointers(_ _args: UnsafeMutableRawPointer?..., body: ([UnsafeRawPointer?]) -> Void) {
    body(unsafeBitCast(_args, to: [UnsafeRawPointer?].self))
}
