//
//  SwiftSyntaxExtensions.swift
//  SwiftGodot
//
//  Created by Elijah Semyonov on 22/04/2025.
//

import SwiftCompilerPlugin
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

extension DeclModifierListSyntax {
    var containsClassOrStatic: Bool {
        contains { modifier in
            switch modifier.name.tokenKind {
            case .keyword(let keyword):
                switch keyword {
                case .static, .class:
                    return true
                default:
                    return false
                }
            default:
                return false
            }
        }
    }
}

extension FunctionEffectSpecifiersSyntax {
    var containsAsyncOrThrows: Bool {
        asyncSpecifier?.presence == .present || throwsClause?.throwsSpecifier.presence == .present
    }
}

extension FunctionDeclSyntax {
    var hasClassOrStaticModifier: Bool {
        modifiers.containsClassOrStatic
    }
    
    var hasAsyncOrThrowsSpecifier: Bool {
        signature.effectSpecifiers?.containsAsyncOrThrows == true
    }
    
    var parameters: FunctionParameterListSyntax {
        signature.parameterClause.parameters
    }
    
    func hasAttribute(named name: String) -> Bool {
        attributes.hasAttribute(named: name)
    }
    
    var hasCallableAttribute: Bool {
        hasAttribute(named: "Callable")
    }

    var hasRpcAttribute: Bool {
        hasAttribute(named: "Rpc")
    }
}

extension FunctionParameterSyntax {
    /// `(arg: Int)` -> `arg: `
    /// `(_ arg: Int)` -> ``
    var labelForCaller: String {
        let first = firstName.text
                    
        if first == "_" {
            return ""
        } else {
            return first + ": "
        }
    }
    
    /// Name as seen by function body
    var internalName: String {
        secondName?.text ?? firstName.text
    }

    /// The default value expression, e.g. `5` in `(b: Int = 5)`, or `nil` if the parameter has no default.
    var defaultValueExpr: ExprSyntax? {
        defaultValue?.value
    }
}

extension VariableDeclSyntax {
    var hasClassOrStaticModifier: Bool {
        modifiers.containsClassOrStatic
    }
    
    func hasAttribute(named name: String) -> Bool {
        attributes.hasAttribute(named: name)
    }
    
    var hasSignalAttribute: Bool {
        hasAttribute(named: "Signal")
    }
    
    var hasExportAttribute: Bool {
        hasAttribute(named: "Export")
    }
}

extension AttributeSyntax.Arguments {
    func argument(labeled label: String) -> LabeledExprSyntax? {
        if case let .argumentList(listSyntax) = self {
            return listSyntax.first { exprSyntax in
                exprSyntax.label?.trimmedDescription == label
            }
        } else {
            return nil
        }
    }
}

extension AttributeSyntax {
    var callableAutoSnakeCaseArgument: Bool {
        get throws {
            guard let exprSyntax = arguments?.argument(labeled: "autoSnakeCase") else {
                return false
            }
            
            let expr = exprSyntax.expression.trimmedDescription
            switch expr {
            case "true":
                return true
            case "false":
                return false
            default:
                throw GodotMacroError.illegalCallableAutoSnakeCaseArgument(expr)
            }
        }
    }
}

extension AttributeSyntax {
    var explicitNameArgument: String? {
        get throws {
            guard let exprSyntax = arguments?.argument(labeled: "explicitName") else {
                return nil
            }
            
            guard let stringExprSyntax: StringLiteralExprSyntax = exprSyntax.expression.as(StringLiteralExprSyntax.self),
                  let expr = stringExprSyntax.segments.first?.as(StringSegmentSyntax.self)?.trimmedDescription,
                  !expr.isEmpty else {
                throw GodotMacroError.invalidExplicitNameArgument(exprSyntax.expression.trimmedDescription)
            }
            return expr
        }
    }

    /// The naming scheme to use, `.swift` if not specified.
    var exportAccessors: ExportAccessorsArgument {
        get throws {
            guard let exprSyntax = arguments?.argument(labeled: "accessors") else {
                return .swift
            }
            let expression = exprSyntax.expression
            if let member = expression.as(MemberAccessExprSyntax.self) {
                switch member.declName.baseName.text {
                case "godot":
                    return .godot
                case "swift":
                    return .swift
                default:
                    break
                }
            } else if let call = expression.as(FunctionCallExprSyntax.self),
                      call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "named",
                      let getter = call.arguments.first(where: { $0.label?.text == "getter" })?.expression.plainStringLiteral,
                      let setter = call.arguments.first(where: { $0.label?.text == "setter" })?.expression.plainStringLiteral,
                      !getter.isEmpty, !setter.isEmpty {
                return .named(getter: getter, setter: setter)
            }
            throw GodotMacroError.invalidExportAccessorsArgument(expression.trimmedDescription)
        }
    }
}

/// What `@Export(accessors:)` scheme to use
enum ExportAccessorsArgument {
    case swift
    case godot
    case named(getter: String, setter: String)
}

extension ExprSyntax {
    /// The text of a string literal without interpolation, or `nil` for any other expression.
    var plainStringLiteral: String? {
        guard let literal = self.as(StringLiteralExprSyntax.self), literal.segments.count == 1,
              let segment = literal.segments.first?.as(StringSegmentSyntax.self) else {
            return nil
        }
        return segment.content.text
    }
}

extension AttributeListSyntax {
    func attribute(named name: String) -> AttributeSyntax? {
        for element in self {
            guard case let .attribute(attribute) = element else {
                continue
            }
                        
            if attribute.attributeName.as(IdentifierTypeSyntax.self)?.name.text == name {
                return attribute
            }
        }
        
        return nil
    }
    
    func hasAttribute(named name: String) -> Bool {
        attribute(named: name) != nil
    }
}

extension PatternBindingSyntax {
    /// Returns `true` if it's a settable variable binding, `false` otherwise
    var isSettableBinding: Bool {
        if let accessors = accessorBlock {
            if CodeBlockSyntax(accessors) != nil {
                return false
            }
            
            if let block = AccessorBlockSyntax(accessors) {
                var hasSet = false
                var hasGet = false
                switch block.accessors {
                case .accessors(let list):
                    for accessor in list {
                        switch accessor.accessorSpecifier.tokenKind {
                        case .keyword(let val):
                            switch val {
                            case .didSet, .willSet:
                                hasSet = true
                                hasGet = true
                            case .set:
                                hasSet = true
                            case .get:
                                hasGet = true
                            default:
                                break
                            }
                        default:
                            break
                        }
                    }
                case .getter:
                    return false
                }
                
                if hasSet == false || hasGet == false {
                    return true
                }
            }
        }
        
        return true
    }
}
