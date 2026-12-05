import SwiftGodot

@Godot
class LifecycleDefaultResource: Resource {}

@Godot
class LifecycleDefaultNode: Node {
    @Export var data: LifecycleDefaultResource = LifecycleDefaultResource()
}

/// Held from Swift until the servers deinitialization stage, when deferred releases are no longer possible.
var lifecycleLateObject: RefCounted?

func registerLifecycleDefaults(level: ExtensionInitializationLevel) {
    if level == .scene {
        register(type: LifecycleDefaultResource.self)
        register(type: LifecycleDefaultNode.self)
        lifecycleLateObject = RefCounted()
    }
}

func unregisterLifecycleDefaults(level: ExtensionInitializationLevel) {
    if level == .servers {
        // Its wrapper deinitializes after the deferred releases stopped. Its reference must still be released.
        lifecycleLateObject = nil
    }
}

@_cdecl("lifecycle_defaults_entry_point")
public func lifecycle_defaults_entry_point(
    godotGetProcAddr: OpaquePointer?,
    libraryPtr: OpaquePointer?,
    extensionPtr: OpaquePointer?
) -> UInt8 {
    guard let godotGetProcAddr, let libraryPtr, let extensionPtr else {
        return 0
    }
    // Keep classes registered until Godot clears its property default cache.
    initializeSwiftModule(
        godotGetProcAddr, libraryPtr, extensionPtr,
        initHook: registerLifecycleDefaults,
        deInitHook: unregisterLifecycleDefaults
    )
    return 1
}
