import SwiftGodot

/// A Swift class whose instance a Godot singleton holds past the servers deinitialization level.
///
/// Godot unregisters the class before it deletes the singleton. Destroying the object after that point reads the
/// freed class entry, so its reference must stay, and Godot must report it as leaked.
@Godot
class LifecycleLateTranslation: Translation {}

/// Leaves objects to Godot singletons that it deletes after the servers deinitialization level.
///
/// By then deferred releases have stopped, so each wrapper deinitializes without queueing its release. The runtime
/// must release the framework objects at the core level, including ones that a release makes Godot drop.
@Godot
class LifecycleLateHolder: Node {
    override func _ready() {
        let action = StringName("lifecycle_late")
        InputMap.addAction(action)
        let key = InputEventKey()
        key.keycode = .a
        InputMap.actionAddEvent(action: action, event: key)

        // When the runtime destroys the InputEventShortcut, Godot drops its last reference to the Shortcut, and
        // then to the Shortcut's event. Their wrappers add their references after the first release.
        let nestedKey = InputEventKey()
        nestedKey.keycode = .b
        let shortcut = Shortcut()
        let events = VariantArray()
        events.append(nestedKey.toVariant())
        shortcut.events = events
        let shortcutEvent = InputEventShortcut()
        shortcutEvent.shortcut = shortcut
        InputMap.actionAddEvent(action: action, event: shortcutEvent)

        let translation = Translation()
        translation.locale = "fr"
        TranslationServer.addTranslation(translation)
        let userTranslation = LifecycleLateTranslation()
        userTranslation.locale = "de"
        TranslationServer.addTranslation(userTranslation)
        // Godot names no class for the leaked instance, because the class is unregistered by then.
        GD.print("LIFECYCLE_LATE_KEPT: \(userTranslation.getInstanceId())")
        GD.print("LIFECYCLE_LATE_READY")
    }
}

#initSwiftExtension(cdecl: "lifecycle_late_entry_point", types: [LifecycleLateHolder.self, LifecycleLateTranslation.self])
