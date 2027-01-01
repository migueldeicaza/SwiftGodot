class Watcher: Node {
    override func _notification(code: Int, reversed: Bool) {}

    override open class var classInitializer: Void {
        let _ = super.classInitializer
        return _initializeClass()
    }

    private static func _initializeClass() {
        guard swiftGodotShouldInitializeClass(type: Watcher.self) else {
            return
        }
        let className = StringName("Watcher")
        if classInitializationLevel.rawValue >= ExtensionInitializationLevel.scene.rawValue {
            // ClassDB singleton is not available prior to `.scene` level
            assert(ClassDB.classExists(class: className))
        }
    }

    override open class func implementedOverrides () -> [StringName] {
        guard !Engine.isEditorHint () else {
            return []
        }
        return super.implementedOverrides () + [
            StringName("_notification"),
        ]
    }

    override open class var _overridesNotification: Bool {
        true
    }
}
