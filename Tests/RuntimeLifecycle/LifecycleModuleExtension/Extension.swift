import SwiftGodot

/// Leaves Godot a compiled GDScript, attached to an object, whose wrappers are released late in shutdown.
///
/// Godot keeps the script and its object alive past the scene tree's teardown and its last MessageQueue flush
/// before extensions deinitialize. Only then are their Swift wrappers released, which queues the release of
/// the native script. Godot uninitializes the GDScript module before its final flush, and releasing a GDScript
/// locks `GDScriptLanguage`'s mutex, so the release must not wait for that flush.
@Godot
class LifecycleScriptHolder: Node {
    override func _ready() {
        let script = GDScript()
        script.sourceCode = """
        extends RefCounted

        func add(a, b):
            return a + b
        """
        let result = script.reload()
        guard result == .ok else {
            GD.print("LIFECYCLE_FAILURE: GDScript.reload() returned \(result)")
            return
        }
        let object = RefCounted()
        object.setScript(script.toVariant())
        GD.print("LIFECYCLE_MODULES_READY")
    }
}

#initSwiftExtension(cdecl: "lifecycle_modules_entry_point", types: [LifecycleScriptHolder.self])
