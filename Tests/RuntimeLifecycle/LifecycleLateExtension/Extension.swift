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
        InputMap.actionAddEvent(action: action, event: shortcutEvent(for: nestedKey))

        // Destroying this event also destroys its scripted key. Before Godot 4.8 the key still has its script instance
        // by then, whose destructor uses the deleted script language.
        let script = GDScript()
        script.sourceCode = "extends InputEventKey"
        guard script.reload() == .ok else {
            GD.print("LIFECYCLE_FAILURE: The script does not compile")
            return
        }
        let scriptedKey = InputEventKey()
        scriptedKey.keycode = .c
        scriptedKey.setScript(Variant(script))
        let scriptedEvent = shortcutEvent(for: scriptedKey)
        InputMap.actionAddEvent(action: action, event: scriptedEvent)
        for object in [scriptedEvent, scriptedEvent.shortcut, scriptedKey, script] as [Object?] {
            GD.print("LIFECYCLE_LATE_SCRIPTED: \(object?.getInstanceId() ?? 0)")
        }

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

    /// Makes an event for a shortcut that holds `key`, also in its metadata as the editor's shortcuts do.
    private func shortcutEvent(for key: InputEventKey) -> InputEventShortcut {
        let events = VariantArray()
        events.append(key.toVariant())
        let shortcut = Shortcut()
        shortcut.events = events
        shortcut.setMeta(name: "original", value: Variant(events))
        let event = InputEventShortcut()
        event.shortcut = shortcut
        return event
    }
}

#initSwiftExtension(cdecl: "lifecycle_late_entry_point", types: [LifecycleLateHolder.self, LifecycleLateTranslation.self])
