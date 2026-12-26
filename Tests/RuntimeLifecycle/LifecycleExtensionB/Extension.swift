import SwiftGodot

// Give the free() probe a distinct name so its references can be counted at exit.
@Godot
class LifecycleFreedObject: Object {}

@Godot
class LifecycleProbeB: Node {
    @Callable
    func freeObject() -> Int64 {
        let object = LifecycleFreedObject()
        let id = object.getInstanceId()
        object.free()
        return Int64(bitPattern: UInt64(id))
    }

    @Callable
    func makeNativeResource() -> Int64 {
        let resource = Resource()
        return Int64(bitPattern: UInt64(resource.getInstanceId()))
    }
}

#initSwiftExtension(cdecl: "lifecycle_b_entry_point", types: [LifecycleFreedObject.self, LifecycleProbeB.self])
