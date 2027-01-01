import SwiftGodot

@Godot
class LifecycleProbeB: Node {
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

#initSwiftExtension(cdecl: "lifecycle_b_entry_point", types: [LifecycleProbeB.self, LifecycleShared.self])
