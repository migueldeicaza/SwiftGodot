import Foundation
import SwiftGodot

@Godot
class LifecycleDefaultResource: Resource {}

@Godot
class LifecycleDefaultNode: Node {
    @Export var data: LifecycleDefaultResource = LifecycleDefaultResource()
}

/// A node that is never freed. While it lives, SwiftGodot can't unregister its class, so the class and its
/// cached property default stay until Godot's final ClassDB cleanup.
var keptNode: LifecycleDefaultNode?

func registerLifecycleDefaults(level: ExtensionInitializationLevel) {
    if level == .scene {
        register(type: LifecycleDefaultResource.self)
        register(type: LifecycleDefaultNode.self)
    } else if level == .editor, ProcessInfo.processInfo.environment["LIFECYCLE_KEEP_CLASSES"] != nil {
        keptNode = LifecycleDefaultNode()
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
    // The hook does not unregister the classes, so SwiftGodot must.
    initializeSwiftModule(
        godotGetProcAddr, libraryPtr, extensionPtr,
        initHook: registerLifecycleDefaults,
        deInitHook: { _ in }
    )
    return 1
}
