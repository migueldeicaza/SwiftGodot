import SwiftGodot

/// An effect that AudioServer holds on a bus. Godot releases it after the `.servers` deinitialization.
@Godot
class LifecycleBusEffect: AudioEffect {
    override func _instantiate() -> AudioEffectInstance? {
        AudioEffectInstance()
    }
}

/// A type whose last reference is dropped by the extension's hook, after the macro unregistered its types.
@Godot
class LifecycleHookHeld: RefCounted {}

/// A parent that the macro registers, with a subclass that the hook registers.
@Godot
class LifecycleMacroParent: RefCounted {}

@Godot
class LifecycleHookChild: LifecycleMacroParent {}

/// A type that is registered while the game runs.
@Godot
class LifecycleLateObject: RefCounted {}

var hookHeldObject: LifecycleHookHeld?
var lateObject: LifecycleLateObject?

@Godot
class LifecycleShutdownProbe: Node {
    override func _ready() {
        AudioServer.addBusEffect(busIdx: 0, effect: LifecycleBusEffect())
        hookHeldObject = LifecycleHookHeld()
        register(type: LifecycleLateObject.self)
        lateObject = LifecycleLateObject()
        GD.print("LIFECYCLE_SHUTDOWN_READY")
    }
}

/// Prints whether `name` is still registered, for the test runner to check.
func reportClass(_ name: StringName, _ stage: String) {
    let state = ClassDB.classExists(class: name) ? "REGISTERED" : "MISSING"
    GD.print("LIFECYCLE_CLASS: \(name) \(stage) \(state)")
}

func lifecycleShutdownHook(level: ExtensionInitializationLevel, initializing: Bool) {
    if initializing {
        if level == .scene {
            register(type: LifecycleHookChild.self)
        }
        return
    }
    switch level {
    case .scene:
        reportClass("LifecycleHookHeld", "scene")
        hookHeldObject = nil
        reportClass("LifecycleLateObject", "scene")
        lateObject = nil
    case .servers:
        // Nothing uses these any more, so they are gone by now.
        reportClass("LifecycleHookHeld", "servers")
        reportClass("LifecycleLateObject", "servers")
        reportClass("LifecycleHookChild", "servers")
        reportClass("LifecycleMacroParent", "servers")
        // AudioServer still has the effect.
        reportClass("LifecycleBusEffect", "servers")
    default:
        break
    }
}

#initSwiftExtension(
    cdecl: "lifecycle_shutdown_entry_point",
    types: [
        LifecycleBusEffect.self,
        LifecycleHookHeld.self,
        LifecycleMacroParent.self,
        LifecycleShutdownProbe.self,
    ],
    hookMethod: lifecycleShutdownHook
)
