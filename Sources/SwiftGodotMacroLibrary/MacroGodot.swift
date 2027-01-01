//
//  GodotMacro.swift
//
//  Created by Miguel de Icaza on 9/25/23.
//
// TODO:
//   - Make it so that if a class has an init() that we do not generate ours,
//     so users can initialize their defaults.   But how do we deal with the
//     requirement to call classInit?
//

import Foundation
import SwiftCompilerPlugin
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// Holds RPC configuration extracted from @Rpc attribute
struct RpcConfiguration {
    let methodName: String
    let godotMethodName: String
    let mode: String           // e.g., ".authority" or ".anyPeer"
    let callLocal: String      // e.g., "true" or "false"
    let transferMode: String   // e.g., ".unreliable" or ".reliable"
    let transferChannel: String // e.g., "0"
}

class GodotMacroProcessor {
    var existingMembers: [String: DeclSyntax] = [:]

    let classInitializerPrinter = CodePrinter()
    let classDecl: ClassDeclSyntax
    let className: String

    /// Tracks functions marked with @Rpc for generating rpcConfig calls
    var rpcConfigurations: [RpcConfiguration] = []

    /// Collects documentation comments for the editor's class reference
    var documentation: EditorDocumentation

    init(classDecl: ClassDeclSyntax) {
        self.classDecl = classDecl
        className = classDecl.name.text
        documentation = EditorDocumentation(className: className)
    }
    
    func checkNameCollision(_ name: String, for decl: DeclSyntax) throws {
        if existingMembers.updateValue(decl, forKey: name) != nil {
            throw GodotMacroError.nameCollision(name)
        }
    }
    
    func classInitSignals(_ declSyntax: MacroExpansionDeclSyntax) throws {
        guard declSyntax.macroName.tokenKind == .identifier("signal") else {
            return
        }
        
        guard let firstArg = declSyntax.arguments.first else {
            return
        }
        
        guard let signalName = firstArg.expression.signalName() else {
            return
        }
        
        documentation.add(
            .signal,
            swiftNames: [signalName.swiftName],
            godotName: signalName.godotName,
            trivia: declSyntax.leadingTrivia
        )

        classInitializerPrinter("""
        SwiftGodotRuntime._registerSignal(
            \(className).\(signalName.swiftName).name, 
            in: className, 
            arguments: \(className).\(signalName.swiftName).arguments
        )
        """)
    }
    
    func processExportGroup(name: String, prefix: String) {
        classInitializerPrinter("""
        SwiftGodotRuntime._addPropertyGroup(className: className, name: "\(name)", prefix: "\(prefix)")
        """)
    }
    
    func processExportSubgroup(name: String, prefix: String) {
        classInitializerPrinter("""
        SwiftGodotRuntime._addPropertySubgroup(className: className, name: "\(name)", prefix: "\(prefix)")
        """)
    }

    func processEnum(_ enumDecl: EnumDeclSyntax) {
        let enumName = enumDecl.name.text
        documentation.addEnum(enumDecl)
        classInitializerPrinter("""
        SwiftGodotRuntime._registerEnumIfPossible(\(className).\(enumName).self)
        """)
    }

    func processFunction(_ funcDecl: FunctionDeclSyntax) throws {
        guard let callableAttribute = funcDecl.attributes.attribute(named: "Callable") else {
            return
        }

        // Godot has two mechanisms to call function, one is its call_func that takes
        // variants, and the other one is ptrcall that takes pointers to the contents of the
        // variants.   Historically, SwiftGodot only supported the former for callbacks
        // and we are slowly support for the rest - since we did not support static functions
        // we can start testing there, and once it is done, we can turn this for everything.
        var generatePtrCall = true

        if funcDecl.hasClassOrStaticModifier {
            generatePtrCall = true
        }
        
        let funcName = funcDecl.name.text
        
        let godotFuncName: String
        let autoSnakeCase = try callableAttribute.callableAutoSnakeCaseArgument
        let explicitName = try callableAttribute.explicitNameArgument
        if autoSnakeCase {
            godotFuncName = funcName.camelCaseToSnakeCase()
        } else if let explicitName {
            godotFuncName = explicitName
        }
        else {
            godotFuncName = funcName
        }

        let signature = funcName + "(" + funcDecl.parameters.map { "\($0.firstName.text):" }.joined() + ")"
        documentation.add(
            .method,
            swiftNames: [signature, funcName],
            godotName: godotFuncName,
            trivia: funcDecl.leadingTrivia,
            attributes: funcDecl.attributes
        )

        let p = classInitializerPrinter

        let arguments = funcDecl
            .parameters
            .map { parameter in
                let typename = parameter.type.trimmedDescription
                return "SwiftGodotRuntime._argumentPropInfo(\(typename).self, name: \"\(parameter.internalName)\")"
            }
            .joined(separator: ",\n")

        // Godot only supports default values for a contiguous run of trailing arguments,
        // matching the `default_arguments` array in `GDExtensionClassMethodInfo`. We expose
        // the longest such trailing run; any earlier Swift defaults are treated as required
        // by Godot (they remain usable when the function is called directly from Swift).
        let parameterList = Array(funcDecl.parameters)
        var trailingDefaultCount = 0
        for parameter in parameterList.reversed() {
            guard parameter.defaultValueExpr != nil else { break }
            trailingDefaultCount += 1
        }

        let defaultArguments = parameterList
            .suffix(trailingDefaultCount)
            .compactMap { parameter -> String? in
                guard let defaultExpr = parameter.defaultValueExpr else { return nil }
                let typename = parameter.type.trimmedDescription
                return "SwiftGodotRuntime._wrapDefaultArgument(SwiftGodotRuntime._wrapCallableResult(\(defaultExpr.trimmedDescription) as \(typename)))"
            }
            .joined(separator: ",\n")

        let returnTypename: String
        if let type = funcDecl.signature.returnClause?.type {
            returnTypename = type.trimmedDescription
        } else {
            returnTypename = "Swift.Void"
        }
        
        let flags: String
        if funcDecl.hasClassOrStaticModifier {
            flags = ".static"
        } else {
            flags = ".default"
        }

        p("SwiftGodotRuntime._registerMethod", .parentheses) {
            p("""
            className: className,
            name: "\(godotFuncName)", 
            flags: \(flags), 
            returnValue: SwiftGodotRuntime._returnValuePropInfo(\(returnTypename).self),    
            """)
            p("arguments: ", .square, afterBlock: ",") {
                p(arguments)
            }
            if trailingDefaultCount > 0 {
                p("defaultArguments: ", .square, afterBlock: ",") {
                    p(defaultArguments)
                }
            }
            p(("function: \(className)._mproxy_\(funcName)") + (generatePtrCall ? "," : ""))
            if generatePtrCall {
                p("""
                ptrFunction: { udata, classInstance, argsPtr, retValue in
                    guard let argsPtr else { GD.print("Godot is not passing the arguments"); return } 
                    \(className)._pproxy_\(funcName) (classInstance, RawArguments(args: argsPtr), retValue)
                }
                
                """)
            }
        }
        
        try checkNameCollision(godotFuncName, for: DeclSyntax(funcDecl))
    }

    /// Processes a function marked with @Rpc to extract RPC configuration
    func processRpcFunction(_ funcDecl: FunctionDeclSyntax) {
        guard funcDecl.hasRpcAttribute else { return }
        guard let rpcAttribute = funcDecl.attributes.attribute(named: "Rpc") else { return }

        let funcName = funcDecl.name.text
        let godotFuncName = funcName.camelCaseToSnakeCase()

        // Parse @Rpc arguments with defaults
        var mode = ".authority"
        var callLocal = "false"
        var transferMode = ".unreliable"
        var transferChannel = "0"

        if let arguments = rpcAttribute.arguments?.as(LabeledExprListSyntax.self) {
            for arg in arguments {
                let label = arg.label?.text ?? ""
                let value = arg.expression.trimmedDescription

                switch label {
                case "mode":
                    mode = value
                case "callLocal":
                    callLocal = value
                case "transferMode":
                    transferMode = value
                case "transferChannel":
                    transferChannel = value
                default:
                    break
                }
            }
        }

        rpcConfigurations.append(RpcConfiguration(
            methodName: funcName,
            godotMethodName: godotFuncName,
            mode: mode,
            callLocal: callLocal,
            transferMode: transferMode,
            transferChannel: transferChannel
        ))
    }

    /// Generates the _before_ready() override if there are any @Rpc functions.
    /// This method is called automatically by the generated Node._ready() proxy.
    func generateBeforeReadyOverride() -> String? {
        guard !rpcConfigurations.isEmpty else { return nil }

        var result = """
        /// Called automatically before `_ready()`. Configures RPC for methods marked with `@Rpc`.
        override open func _before_ready() {
            super._before_ready()

        """

        for config in rpcConfigurations {
            result += """
                rpcConfig(
                    method: StringName("\(config.godotMethodName)"),
                    config: Variant([
                        "rpc_mode": Variant(MultiplayerAPI.RPCMode\(config.mode).rawValue),
                        "call_local": Variant(\(config.callLocal)),
                        "transfer_mode": Variant(MultiplayerPeer.TransferMode\(config.transferMode).rawValue),
                        "channel": Variant(\(config.transferChannel))
                    ] as GDictionary)
                )

            """
        }

        result += "    }"
        return result
    }

    func processVariable(_ varDecl: VariableDeclSyntax, previousGroupPrefix: String?, previousSubgroupPrefix: String?) throws {
        if varDecl.hasExportAttribute {
            try processExportVariable(varDecl, prefix: previousSubgroupPrefix ?? previousGroupPrefix)
        } else if varDecl.hasSignalAttribute {
            try processSignalVariable(varDecl, prefix: previousSubgroupPrefix ?? previousGroupPrefix)
        }
    }
    
    // Returns true if it used "tryCase"
    func processExportVariable (_ varDecl: VariableDeclSyntax, prefix: String?) throws {
        assert(varDecl.hasExportAttribute)
        
        if varDecl.hasClassOrStaticModifier {
            throw GodotMacroError.unsupportedStaticMember
        }
        
        guard let exportAttribute = varDecl.attributes.attribute(named: "Export") else {
            fatalError("`processExportVariable` called for variable without `Export` attribute")
        }
                        
        // We cornered ourselves by not having named parameters for the first two arguments
        let labeledExpressionList = exportAttribute.arguments?.as(LabeledExprListSyntax.self)

        // If the first argument is unlabeled and a MemberAccessExprSyntax, it's the hint, and an unlabeled second
        // argument is the hint string. Labeled arguments (`usage:`, `explicitName:`) can follow either.
        let unlabeledArguments = labeledExpressionList?.prefix { $0.label == nil }
        let hintExpr = unlabeledArguments?.first?.expression.as(MemberAccessExprSyntax.self)?.declName
        let hintStrExpr = hintExpr == nil ? nil : unlabeledArguments?.dropFirst().first?.expression

        let usageExpr = labeledExpressionList?.first { labelExpr in
            labelExpr.label?.text == "usage"
        }

        for binding in varDecl.bindings {
            guard let ips = binding.pattern.as(IdentifierPatternSyntax.self) else {
                throw GodotMacroError.noIdentifier(binding)
            }
            
            // Determine if this property needs a setter (same logic as Export macro)
            let needsSetter = Self.bindingNeedsSetter(variableDecl: varDecl, binding: binding)
            
            let varNameWithPrefix = ips.identifier.text
            let varNameWithoutPrefix = String(varNameWithPrefix.trimmingPrefix(prefix ?? ""))
            var nameGodotSees: String
            if let explicitName = try exportAttribute.explicitNameArgument {
                nameGodotSees = explicitName
            } else {
                nameGodotSees = varNameWithPrefix.camelCaseToSnakeCase()
            }

            documentation.add(
                .member,
                swiftNames: [varNameWithPrefix],
                godotName: nameGodotSees,
                trivia: varDecl.leadingTrivia,
                attributes: varDecl.attributes
            )
            
            
            // For the case where there is no setter, set the proxySetterName to the empty string
            let proxySetterName = needsSetter ? "_mproxy_set_\(varNameWithPrefix)" : ""
            let proxyGetterName = "_mproxy_get_\(varNameWithPrefix)"
            // The accessors carry a `swift_` prefix so they can't share the name of an inherited engine method.
            // Example: `@Export var name` on a Resource would otherwise register `get_name`/`set_name`, which Godot 4.8
            // rejects as shadowing.
            // `swift_` was chosen over something simpler like `_` because Godot themselves could (and have) reasonably use that themselves
            // and I felt it removes any ambiguity as to what the symbol means if the name is ever seen.
            // In case you need to export the original accessor names, such as providing an API to GDScript or if you want to specify the accessors
            // you can use `@Export(accessors:)` `.godot` gives plain `get_`/`set_` names. `.named` allows you to specify exactly what you want.
            let setterName: String
            let getterName: String
            switch try exportAttribute.exportAccessors {
            case .swift:
                setterName = "swift_set_\(varNameWithoutPrefix.camelCaseToSnakeCase())"
                getterName = "swift_get_\(varNameWithoutPrefix.camelCaseToSnakeCase())"
            case .godot:
                let accessorBase = try exportAttribute.explicitNameArgument ?? varNameWithoutPrefix.camelCaseToSnakeCase()
                setterName = "set_\(accessorBase)"
                getterName = "get_\(accessorBase)"
            case .named(let getter, let setter):
                setterName = setter
                getterName = getter
            }
            
            // Do not throw for read-only properties anymore; allow registration to proceed.
            // Keep building the args list as before.
            var args: [String] = [
                "at: \\\(className).\(varNameWithPrefix)",
                "name: \"\(nameGodotSees)\""
            ]
            
            if let hint = hintExpr?.trimmedDescription {
                args.append("userHint: .\(hint)")
            } else {
                args.append("userHint: nil")
            }
            
            if let hintStr = hintStrExpr?.trimmedDescription {
                args.append("userHintStr: \(hintStr)")
            } else {
                args.append("userHintStr: nil")
            }
            
            if let usage = usageExpr?.expression.trimmedDescription {
                args.append("userUsage: \(usage)")
            } else {
                args.append("userUsage: nil")
            }
            
            let argsStr = args.joined(separator: ",\n")
            
            let p = classInitializerPrinter
                        
            p("SwiftGodotRuntime._registerPropertyWithGetterSetter", .parentheses) {
                p("className: className,")
                p("info: SwiftGodotRuntime._propInfo", .parentheses, afterBlock: ",") {
                    p(argsStr)
                }
                let setterFunction = needsSetter ? "\(className).\(proxySetterName)" : "nil"
                let setterNameArg = needsSetter ? "\"\(setterName)\"" : "StringName()"

                p("""
                getterName: "\(getterName)\",
                setterName: \(setterNameArg),
                getterFunction: \(className).\(proxyGetterName),
                setterFunction: \(setterFunction)
                """)
            }
            
            try checkNameCollision(getterName, for: DeclSyntax(varDecl))
            if needsSetter {
                try checkNameCollision(setterName, for: DeclSyntax(varDecl))
            }
        }
    }
        
    func processSignalVariable(_ varDecl: VariableDeclSyntax, prefix: String?) throws {
        if varDecl.hasClassOrStaticModifier {
            throw GodotMacroError.unsupportedStaticMember
        }

        for binding in varDecl.bindings {
            guard let ips = binding.pattern.as(IdentifierPatternSyntax.self) else {
                throw GodotMacroError.noIdentifier(binding)
            }
            
            let nameWithPrefix = ips.identifier.text
            let name = String(nameWithPrefix.trimmingPrefix(prefix ?? ""))
            let godotName = name.camelCaseToSnakeCase()

            documentation.add(
                .signal,
                swiftNames: [nameWithPrefix],
                godotName: godotName,
                trivia: varDecl.leadingTrivia,
                attributes: varDecl.attributes
            )

            guard let typeAnnotation = binding.typeAnnotation else {
                throw GodotMacroError.signalMacroNoType(nameWithPrefix)
            }
            
            let typeName = typeAnnotation.type.trimmedDescription
            
            // Collect optional variadic names from @Signal attribute on this variable
            var namesExpr = "[]"
            if let signalAttr = varDecl.attributes.attribute(named: "Signal"), let argList = signalAttr.arguments?.as(LabeledExprListSyntax.self) {
                var parts: [String] = []
                for arg in argList {
                    let expr = arg.expression
                    if let str = expr.as(StringLiteralExprSyntax.self) {
                        let text = str.segments.compactMap { seg -> String? in
                            if let s = seg.as(StringSegmentSyntax.self) { return s.content.text }
                            return nil
                        }.joined()
                        parts.append("\"\(text)\"")
                    } else {
                        parts.append(expr.trimmedDescription)
                    }
                }
                namesExpr = "[" + parts.joined(separator: ", ") + "]"
            }

            classInitializerPrinter("""
            \(typeName).register(as: \"\(godotName)\", in: className, names: \(namesExpr))
            """)
            
            try checkNameCollision(godotName, for: DeclSyntax(varDecl))
        }
    }

    func processType() throws -> String {
        let p = classInitializerPrinter

        documentation.setClassComment(from: classDecl, attributes: classDecl.attributes)
        
        try p("private static func _initializeClass()", .curly) {
            p("""
            guard swiftGodotShouldInitializeClass(type: \(className).self) else { return }
            let className = StringName("\(className)")
            if classInitializationLevel.rawValue >= ExtensionInitializationLevel.scene.rawValue {
                // ClassDB singleton is not available prior to `.scene` level
                assert(ClassDB.classExists(class: className))
            }            
            """)
            var previousGroupPrefix: String? = nil
            var previousSubgroupPrefix: String? = nil
            for member in classDecl.memberBlock.members.enumerated() {
                let decl = member.element.decl
                let macroExpansion = MacroExpansionDeclSyntax(decl)
                
                if let name = macroExpansion?.exportGroupName {
                    previousGroupPrefix = macroExpansion?.exportGroupPrefix ?? ""
                    processExportGroup(name: name, prefix: previousGroupPrefix ?? "")
                } else if let name = macroExpansion?.exportSubgroupName {
                    previousSubgroupPrefix = macroExpansion?.exportSubgroupPrefix ?? ""
                    processExportSubgroup(name: name, prefix: previousSubgroupPrefix ?? "")
                } else if let funcDecl = FunctionDeclSyntax(decl) {
                    try processFunction (funcDecl)
                    processRpcFunction(funcDecl)
                } else if let varDecl = VariableDeclSyntax(decl) {
                    try processVariable(
                        varDecl,
                        previousGroupPrefix: previousGroupPrefix,
                        previousSubgroupPrefix: previousSubgroupPrefix
                    )
                } else if let enumDecl = EnumDeclSyntax(decl) {
                    processEnum(enumDecl)
                } else if let macroExpansion {
                    try classInitSignals(macroExpansion)
                }
            }
        }
        
        return classInitializerPrinter.result
    }

    /// Determines whether a binding is settable based on its syntax.
    /// - Rules:
    ///   - `let` bindings are never settable.
    ///   - `var` without an accessor block is a stored property -> settable.
    ///   - Accessor block:
    ///       - `.getter` form is read-only -> not settable.
    ///       - `.accessors` is settable if it contains `set`, `_modify`, `willSet`, or `didSet`.
    private static func bindingNeedsSetter(variableDecl: VariableDeclSyntax, binding: PatternBindingSyntax) -> Bool {
        // If it's a 'let', it's not settable
        if case .keyword(.let) = variableDecl.bindingSpecifier.tokenKind {
            return false
        }
        
        // No accessor block => stored property => settable
        guard let accessorBlock = binding.accessorBlock else {
            return true
        }
        
        switch accessorBlock.accessors {
        case .getter:
            // Shorthand getter-only computed property
            return false
        case .accessors(let list):
            // If we have an explicit 'set' or '_modify', it's settable.
            // Also consider observers (willSet/didSet) which imply write-ability for stored properties.
            return list.contains { accessor in
                switch accessor.accessorSpecifier.tokenKind {
                case .keyword(.set),
                     .keyword(._modify),
                     .keyword(.willSet),
                     .keyword(.didSet):
                    return true
                default:
                    return false
                }
            }
        #if RESILIENT_LIBRARIES
        @unknown default:
            return false
        #endif
        }
    }
}

extension String {
    func camelCaseToSnakeCase() -> String {
        let acronymPattern = "([A-Z]+)([A-Z][a-z]|[0-9])"
        let normalPattern = "([a-z0-9])([A-Z])"
        return processCamelCaseRegex(pattern: acronymPattern)?
            .processCamelCaseRegex(pattern: normalPattern)?.lowercased() ?? lowercased()
    }

    fileprivate func processCamelCaseRegex(pattern: String) -> String? {
        let regex = try? NSRegularExpression(pattern: pattern, options: [])
        let range = NSRange(location: 0, length: count)
        return regex?.stringByReplacingMatches(in: self, options: [], range: range, withTemplate: "$1_$2")
    }
}

func camelToSnake(_ s: String) -> String {
    // Godot's virtual method names separate a letter from a following digit
    // (`_forward_3d_gui_input`), while camelCaseToSnakeCase only splits on case
    // changes, so `_forward3dGuiInput` would register as `_forward3d_gui_input`
    // and the virtual would never be looked up.
    var result = s
    if let regex = try? NSRegularExpression(pattern: "([a-zA-Z])([0-9])") {
        result = regex.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: result.utf16.count), withTemplate: "$1_$2")
    }
    return result.camelCaseToSnakeCase()
        .replacingOccurrences(of: "2_D", with: "2D").replacingOccurrences(of: "3_D", with: "3D")
        .replacingOccurrences(of: "2_d", with: "2d").replacingOccurrences(of: "3_d", with: "3d")
}

///
/// The Godot macro is applied to a class and it generates the boilerplate
/// `init(nativeHandle:)` and `init()` constructors along with the
/// static class initializer for any exported properties and methods.
///
public struct GodotMacro: MemberMacro {
    
    public static func expansion(of node: AttributeSyntax,
                                 providingMembersOf declaration: some DeclGroupSyntax,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        
        guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
            let classError = Diagnostic(node: declaration.root, message: GodotMacroError.godotMacroNotOnClass)
            context.diagnose(classError)
            return []
        }
        
        let processor = GodotMacroProcessor(classDecl: classDecl)
        do {
            let classInit = try processor.processType()

            let isFinal = classDecl.modifiers
                .map(\.name.tokenKind)
                .contains(.keyword(.final))

            let accessControlLevel = isFinal ? "public" : "open"
            let isMainActor = classDecl.attributes.contains { attr in
                if let attrIdent = attr.as(AttributeSyntax.self)?.attributeName.as(IdentifierTypeSyntax.self) {
                    return attrIdent.name.text == "MainActor"
                }
                return false
            }

            let classInitProperty: DeclSyntax
            if isMainActor {
                classInitProperty = DeclSyntax(
                """
                override \(raw: accessControlLevel) class var classInitializer: Void {
                    let _ = super.classInitializer
                    MainActor.assumeIsolated {
                        _initializeClass()
                    }
                }
                """
                )
            } else {
                classInitProperty = DeclSyntax(
                """
                override \(raw: accessControlLevel) class var classInitializer: Void {
                    let _ = super.classInitializer
                    return _initializeClass()
                }
                """
                )
            }
            
            var decls = [classInitProperty, DeclSyntax(stringLiteral: classInit)]

            // Now look for overrides of Godot functions
            let functions = classDecl.memberBlock.members
                        .compactMap { $0.decl.as(FunctionDeclSyntax.self) }
                        .filter { $0.name.text.starts(with: "_") }
                        .filter { $0.modifiers.contains(where: { $0.name.text == "override" }) == true }
            
            if functions.count > 0 {
                let stringNames = functions.map { function in
                    let functionName = function.name.text
                    let stringName = "StringName(\"\(camelToSnake (functionName))\")" // TODO: convert to Godot naming convention
                    return stringName
                }
                
                var isTool: Bool = false
                if case let .argumentList (arguments) = node.arguments, let expression = arguments.first?.expression {
                    isTool = expression.trimmedDescription.hasSuffix(".tool")
                }
                
                var implementedOverridesDecl = "override \(accessControlLevel) class func implementedOverrides () -> [StringName] {\n"
                if !isTool {
                    implementedOverridesDecl += "guard !Engine.isEditorHint () else { return [] }\n"
                }
                implementedOverridesDecl += "return super.implementedOverrides () + [\n"
                for name in stringNames {
                    implementedOverridesDecl.append("    \(name),\n")
                }
                implementedOverridesDecl.append("]\n}")
                decls.append (DeclSyntax(extendedGraphemeClusterLiteral: implementedOverridesDecl))
            }

            // Godot only sends notifications to classes that ask for them. See `Wrapped._overridesNotification`.
            // Unlike `implementedOverrides`, this is also true in the editor, where notifications have always been
            // delivered to tool and non-tool classes alike.
            if functions.contains(where: { $0.name.text == "_notification" }) {
                decls.append(DeclSyntax(stringLiteral: "override \(accessControlLevel) class var _overridesNotification: Bool { true }"))
            }

            // Generate _before_ready() override if there are any @Rpc functions
            if let beforeReadyOverride = processor.generateBeforeReadyOverride() {
                decls.append(DeclSyntax(stringLiteral: beforeReadyOverride))
            }

            // Class reference for the editor, from the documentation comments. The text is
            // only compiled into modules that define SWIFTGODOT_INCLUDE_EDITOR_DOCUMENTATION,
            // so comments do not end up in shipped builds unless a project asks for it.
            if EditorDocumentation.isEnabled {
                let isolation = isMainActor ? "nonisolated " : ""
                let body: String
                if let xml = processor.documentation.xml() {
                    body = """
                    #if SWIFTGODOT_INCLUDE_EDITOR_DOCUMENTATION
                    return \(swiftStringLiteral(xml))
                    #else
                    return nil
                    #endif
                    """
                } else {
                    body = "nil"
                }
                decls.append(DeclSyntax(stringLiteral: """
                \(isolation)override \(accessControlLevel) class var _editorDocumentation: String? {
                \(body)
                }
                """))
            }

            return decls
        } catch {
            let diagnostic: Diagnostic
            if let detail = error as? GodotMacroError {
                diagnostic = Diagnostic(node: declaration.root, message: detail)
            } else {
                diagnostic = Diagnostic(node: declaration.root, message: GodotMacroError.unknownError(error))
            }
            context.diagnose(diagnostic)
            return []
        }
    }
}

/// The set of macros this plugin implements.
///
/// The entry point lives in `main.swift` (source builds) and in
/// `PrebuiltEntry.swift` (prebuilt plugin builds), so this type must not carry
/// `@main`: the prebuilt build compiles these sources as a static library, and
/// `@main` would emit a second `main` symbol into the archive.
struct SwiftGodotCompilerPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        GodotMacro.self,
        GodotCallable.self,
        GodotExport.self,
        GodotRpc.self,
        GodotMacroExportGroup.self,
        InitSwiftExtensionMacro.self,
        NativeHandleDiscardingMacro.self,
        PickerNameProviderMacro.self,
        SceneTreeMacro.self,
        Texture2DLiteralMacro.self,
        SignalMacro.self,
        SignalAttachmentMacro.self,
    ]
}

private extension MacroExpansionDeclSyntax {
    private var isExportGroup: Bool {
        macroName.text == "exportGroup"
    }
    
    private var isExportSubgroup: Bool {
        macroName.text == "exportSubgroup"
    }
    
    var exportGroupPrefix: String? {
        guard isExportGroup, arguments.count == 2, let argument = arguments.last else { return nil }
        return LabeledExprSyntax (argument)?
            .expression
            .as(StringLiteralExprSyntax.self)?
            .segments
            .first?
            .as(StringSegmentSyntax.self)?
            .content
            .text
    }
    
    var exportGroupName: String? {
        guard isExportGroup, arguments.count >= 1, let argument = arguments.first else { return nil }
        return LabeledExprSyntax (argument)?
            .expression
            .as(StringLiteralExprSyntax.self)?
            .segments
            .first?
            .as(StringSegmentSyntax.self)?
            .content
            .text
    }
    
    var exportSubgroupPrefix: String? {
        guard isExportSubgroup, arguments.count == 2, let argument = arguments.last else { return nil }
        return LabeledExprSyntax (argument)?
            .expression
            .as(StringLiteralExprSyntax.self)?
            .segments
            .first?
            .as(StringSegmentSyntax.self)?
            .content
            .text
    }
    
    var exportSubgroupName: String? {
        guard isExportSubgroup, arguments.count >= 1, let argument = arguments.first else { return nil }
        return LabeledExprSyntax (argument)?
            .expression
            .as(StringLiteralExprSyntax.self)?
            .segments
            .first?
            .as(StringSegmentSyntax.self)?
            .content
            .text
    }
}
