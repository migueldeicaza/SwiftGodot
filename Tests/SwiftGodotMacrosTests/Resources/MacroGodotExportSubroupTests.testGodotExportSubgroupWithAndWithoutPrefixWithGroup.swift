class Car: Node {
    var vin: String = ""

    static func _mproxy_set_vin(pInstance: UnsafeRawPointer?, arguments: borrowing SwiftGodotRuntime.Arguments) -> SwiftGodotRuntime.FastVariant? {
        guard let object = _unwrap(self, pInstance: pInstance) else {
            SwiftGodotRuntime.GD.printErr("Error calling setter for vin: failed to unwrap instance \(String(describing: pInstance))")
            return nil
        }

        SwiftGodotRuntime._invokeSetter(arguments, "vin", object.vin) {
            object.vin = $0
        }
        return nil
    }

    static func _mproxy_get_vin(pInstance: UnsafeRawPointer?, arguments: borrowing SwiftGodotRuntime.Arguments) -> SwiftGodotRuntime.FastVariant? {
        guard let object = _unwrap(self, pInstance: pInstance) else {
            SwiftGodotRuntime.GD.printErr("Error calling getter for vin: failed to unwrap instance \(String(describing: pInstance))")
            return nil
        }

        return SwiftGodotRuntime._invokeGetter(object.vin)
    }
    var ymms_year: Int = 1998

    static func _mproxy_set_ymms_year(pInstance: UnsafeRawPointer?, arguments: borrowing SwiftGodotRuntime.Arguments) -> SwiftGodotRuntime.FastVariant? {
        guard let object = _unwrap(self, pInstance: pInstance) else {
            SwiftGodotRuntime.GD.printErr("Error calling setter for ymms_year: failed to unwrap instance \(String(describing: pInstance))")
            return nil
        }

        SwiftGodotRuntime._invokeSetter(arguments, "ymms_year", object.ymms_year) {
            object.ymms_year = $0
        }
        return nil
    }

    static func _mproxy_get_ymms_year(pInstance: UnsafeRawPointer?, arguments: borrowing SwiftGodotRuntime.Arguments) -> SwiftGodotRuntime.FastVariant? {
        guard let object = _unwrap(self, pInstance: pInstance) else {
            SwiftGodotRuntime.GD.printErr("Error calling getter for ymms_year: failed to unwrap instance \(String(describing: pInstance))")
            return nil
        }

        return SwiftGodotRuntime._invokeGetter(object.ymms_year)
    }
    var ymms_make: String = "Honda"

    static func _mproxy_set_ymms_make(pInstance: UnsafeRawPointer?, arguments: borrowing SwiftGodotRuntime.Arguments) -> SwiftGodotRuntime.FastVariant? {
        guard let object = _unwrap(self, pInstance: pInstance) else {
            SwiftGodotRuntime.GD.printErr("Error calling setter for ymms_make: failed to unwrap instance \(String(describing: pInstance))")
            return nil
        }

        SwiftGodotRuntime._invokeSetter(arguments, "ymms_make", object.ymms_make) {
            object.ymms_make = $0
        }
        return nil
    }

    static func _mproxy_get_ymms_make(pInstance: UnsafeRawPointer?, arguments: borrowing SwiftGodotRuntime.Arguments) -> SwiftGodotRuntime.FastVariant? {
        guard let object = _unwrap(self, pInstance: pInstance) else {
            SwiftGodotRuntime.GD.printErr("Error calling getter for ymms_make: failed to unwrap instance \(String(describing: pInstance))")
            return nil
        }

        return SwiftGodotRuntime._invokeGetter(object.ymms_make)
    }
    var ymms_model: String = "Odyssey"

    static func _mproxy_set_ymms_model(pInstance: UnsafeRawPointer?, arguments: borrowing SwiftGodotRuntime.Arguments) -> SwiftGodotRuntime.FastVariant? {
        guard let object = _unwrap(self, pInstance: pInstance) else {
            SwiftGodotRuntime.GD.printErr("Error calling setter for ymms_model: failed to unwrap instance \(String(describing: pInstance))")
            return nil
        }

        SwiftGodotRuntime._invokeSetter(arguments, "ymms_model", object.ymms_model) {
            object.ymms_model = $0
        }
        return nil
    }

    static func _mproxy_get_ymms_model(pInstance: UnsafeRawPointer?, arguments: borrowing SwiftGodotRuntime.Arguments) -> SwiftGodotRuntime.FastVariant? {
        guard let object = _unwrap(self, pInstance: pInstance) else {
            SwiftGodotRuntime.GD.printErr("Error calling getter for ymms_model: failed to unwrap instance \(String(describing: pInstance))")
            return nil
        }

        return SwiftGodotRuntime._invokeGetter(object.ymms_model)
    }
    var ymms_series: String = "LX"

    static func _mproxy_set_ymms_series(pInstance: UnsafeRawPointer?, arguments: borrowing SwiftGodotRuntime.Arguments) -> SwiftGodotRuntime.FastVariant? {
        guard let object = _unwrap(self, pInstance: pInstance) else {
            SwiftGodotRuntime.GD.printErr("Error calling setter for ymms_series: failed to unwrap instance \(String(describing: pInstance))")
            return nil
        }

        SwiftGodotRuntime._invokeSetter(arguments, "ymms_series", object.ymms_series) {
            object.ymms_series = $0
        }
        return nil
    }

    static func _mproxy_get_ymms_series(pInstance: UnsafeRawPointer?, arguments: borrowing SwiftGodotRuntime.Arguments) -> SwiftGodotRuntime.FastVariant? {
        guard let object = _unwrap(self, pInstance: pInstance) else {
            SwiftGodotRuntime.GD.printErr("Error calling getter for ymms_series: failed to unwrap instance \(String(describing: pInstance))")
            return nil
        }

        return SwiftGodotRuntime._invokeGetter(object.ymms_series)
    }

    override open class var classInitializer: Void {
        let _ = super.classInitializer
        return _initializeClass()
    }

    private static func _initializeClass() {
        guard swiftGodotShouldInitializeClass(type: Car.self) else {
            return
        }
        let className = StringName("Car")
        if classInitializationLevel.rawValue >= ExtensionInitializationLevel.scene.rawValue {
            // ClassDB singleton is not available prior to `.scene` level
            assert(ClassDB.classExists(class: className))
        }
        SwiftGodotRuntime._addPropertyGroup(className: className, name: "Vehicle", prefix: "")
        SwiftGodotRuntime._addPropertySubgroup(className: className, name: "VIN", prefix: "")
        SwiftGodotRuntime._registerPropertyWithGetterSetter(
            className: className,
            info: SwiftGodotRuntime._propInfo(
                at: \Car.vin,
                name: "vin",
                userHint: nil,
                userHintStr: nil,
                userUsage: nil
            ),
            getterName: "swift_get_vin",
            setterName: "swift_set_vin",
            getterFunction: Car._mproxy_get_vin,
            setterFunction: Car._mproxy_set_vin
        )
        SwiftGodotRuntime._addPropertySubgroup(className: className, name: "YMMS", prefix: "ymms_")
        SwiftGodotRuntime._registerPropertyWithGetterSetter(
            className: className,
            info: SwiftGodotRuntime._propInfo(
                at: \Car.ymms_year,
                name: "ymms_year",
                userHint: nil,
                userHintStr: nil,
                userUsage: nil
            ),
            getterName: "swift_get_year",
            setterName: "swift_set_year",
            getterFunction: Car._mproxy_get_ymms_year,
            setterFunction: Car._mproxy_set_ymms_year
        )
        SwiftGodotRuntime._registerPropertyWithGetterSetter(
            className: className,
            info: SwiftGodotRuntime._propInfo(
                at: \Car.ymms_make,
                name: "ymms_make",
                userHint: nil,
                userHintStr: nil,
                userUsage: nil
            ),
            getterName: "swift_get_make",
            setterName: "swift_set_make",
            getterFunction: Car._mproxy_get_ymms_make,
            setterFunction: Car._mproxy_set_ymms_make
        )
        SwiftGodotRuntime._registerPropertyWithGetterSetter(
            className: className,
            info: SwiftGodotRuntime._propInfo(
                at: \Car.ymms_model,
                name: "ymms_model",
                userHint: nil,
                userHintStr: nil,
                userUsage: nil
            ),
            getterName: "swift_get_model",
            setterName: "swift_set_model",
            getterFunction: Car._mproxy_get_ymms_model,
            setterFunction: Car._mproxy_set_ymms_model
        )
        SwiftGodotRuntime._registerPropertyWithGetterSetter(
            className: className,
            info: SwiftGodotRuntime._propInfo(
                at: \Car.ymms_series,
                name: "ymms_series",
                userHint: nil,
                userHintStr: nil,
                userUsage: nil
            ),
            getterName: "swift_get_series",
            setterName: "swift_set_series",
            getterFunction: Car._mproxy_get_ymms_series,
            setterFunction: Car._mproxy_set_ymms_series
        )
    }
}
