import SwiftGodot

@Godot
class LifecycleNodeA: Node {
    /// Wraps an object that Godot holds. The wrapper dies when this returns.
    @Callable func wrapResource(resource: Resource?) -> Bool {
        resource != nil
    }

    @Callable
    func makeNativeResource() -> Int64 {
        let resource = Resource()
        return Int64(bitPattern: UInt64(resource.getInstanceId()))
    }
}

/// Both extensions have a class with this name. Godot takes it from the one that loads first.
@Godot
class LifecycleShared: RefCounted {}

#initSwiftExtension(
    cdecl: "lifecycle_a_entry_point",
    types: [LifecycleNodeA.self],
    hookMethod: { level, initializing in
        // Nothing here unregisters this class, so SwiftGodot must.
        if initializing && level == .scene {
            register(type: LifecycleShared.self)
        }
    }
)
