import SwiftGodot

@Godot
class LifecycleProbeB: Node {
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
