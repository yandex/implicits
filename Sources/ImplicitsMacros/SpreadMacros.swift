// Copyright 2026 Yandex LLC. All rights reserved.

import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `@Spreadable`: generates `_ImplicitSpreadable` from the `@Given` and
/// `@Spread` fields of the type. The static analyzer reads the same markers,
/// so both use the rules checked here.
public struct SpreadableMacro: ExtensionMacro {
  public static func expansion(
    of _: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingExtensionsOf type: some TypeSyntaxProtocol,
    conformingTo _: [TypeSyntax],
    in _: some MacroExpansionContext
  ) throws -> [ExtensionDeclSyntax] {
    if declaration.is(ProtocolDeclSyntax.self) || declaration.is(ActorDeclSyntax.self) {
      throw SpreadError.unsupportedDeclaration
    }
    let genericParameters = Set(
      declaration.genericParameterClause?.parameters.map(\.name.text) ?? []
    )
    var lines: [String] = []
    for member in declaration.memberBlock.members {
      guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
      for attribute in variable.attributes {
        guard let attribute = attribute.as(AttributeSyntax.self) else { continue }
        let name = attribute.attributeName.trimmedDescription
        for binding in variable.bindings {
          guard let id = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
          else { continue }
          let type = binding.typeAnnotation?.type
          switch name {
          case SpreadName.given:
            if case let .argumentList(args) = attribute.arguments, let key = args.first {
              lines.append("writer.give(self.\(id), \(key.expression.trimmedDescription))")
              continue
            }
            // A type key is the written type: the analyzer does not infer it.
            guard let type else { throw SpreadError.givenNeedsType(id) }
            if type.mentions(genericParameters) {
              throw SpreadError.givenTypeIsGeneric(id)
            }
            lines.append("writer.give(self.\(id))")
          case SpreadName.spread:
            if let type, type.mentions(genericParameters) {
              throw SpreadError.spreadTypeIsGeneric(id)
            }
            lines.append("writer.spread(self.\(id))")
          default:
            break
          }
        }
      }
    }
    let isPublic = declaration.modifiers.contains {
      $0.name.tokenKind == .keyword(.public) || $0.name.tokenKind == .keyword(.open)
    }
    let isMainActor = declaration.attributes.contains {
      $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "MainActor"
    }
    // A main-actor type reads its fields on the main actor (SE-0470).
    let conformance = isMainActor ? "@MainActor _ImplicitSpreadable" : "_ImplicitSpreadable"
    let ext: DeclSyntax = """
    extension \(type.trimmed): \(raw: conformance) {
      \(raw: isPublic ? "public " : "")func _implicitSpread(_ writer: _ImplicitSpreadWriter) {
        \(raw: lines.joined(separator: "\n"))
      }
    }
    """
    return [ext.cast(ExtensionDeclSyntax.self)]
  }
}

/// `@Given`: a marker read by `@Spreadable`. Rejects placements that the
/// generated conformance would silently skip.
public struct GivenMacro: PeerMacro {
  public static func expansion(
    of _: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    try requireSpreadableOwner(context, error: .givenOutsideSpreadable)
    if let variable = declaration.as(VariableDeclSyntax.self),
       variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.lazy) }) {
      // Spread reads every given field, so it would initialize the field
      // at the spread site.
      throw SpreadError.givenIsLazy
    }
    return []
  }
}

/// `@Spread` on a member: a marker read by `@Spreadable`. On a local
/// variable the name resolves to the `Spread` property wrapper instead.
public struct SpreadMemberMacro: PeerMacro {
  public static func expansion(
    of _: AttributeSyntax,
    providingPeersOf _: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    try requireSpreadableOwner(context, error: .spreadOutsideSpreadable)
    return []
  }
}

private func requireSpreadableOwner(
  _ context: some MacroExpansionContext, error: SpreadError
) throws {
  guard let owner = context.lexicalContext.first else { throw error }
  if owner.is(ExtensionDeclSyntax.self) {
    throw SpreadError.markerInExtension
  }
  let attributes = owner.asProtocol(WithAttributesSyntax.self)?.attributes
  let isSpreadable = attributes?.contains {
    $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == SpreadName.spreadable
  } ?? false
  if !isSpreadable {
    throw error
  }
}

private enum SpreadName {
  static let given = "Given"
  static let spread = "Spread"
  static let spreadable = "Spreadable"
}

private enum SpreadError: Error, CustomStringConvertible {
  case unsupportedDeclaration
  case givenNeedsType(String)
  case givenTypeIsGeneric(String)
  case spreadTypeIsGeneric(String)
  case givenIsLazy
  case givenOutsideSpreadable
  case spreadOutsideSpreadable
  case markerInExtension

  var description: String {
    switch self {
    case .unsupportedDeclaration:
      "'@Spreadable' applies to a struct, class or enum; protocols and actors are not supported"
    case let .givenNeedsType(name):
      "'@Given' without a key requires an explicit type: '@Given var \(name): T'"
    case let .givenTypeIsGeneric(name):
      "'@Given' on '\(name)' derives its key from a generic parameter; use a named key: '@Given(\\.key)'"
    case let .spreadTypeIsGeneric(name):
      "'@Spread' on '\(name)' has a generic parameter type; spread a concrete type"
    case .givenIsLazy:
      "'@Given' cannot be applied to a 'lazy' property: spread would initialize it at the spread site"
    case .givenOutsideSpreadable:
      "'@Given' works only inside a '@Spreadable' type"
    case .spreadOutsideSpreadable:
      "'@Spread' on a property works only inside a '@Spreadable' type; to spread a value into the scope, use '@Spread' on a local variable"
    case .markerInExtension:
      "'@Given' and '@Spread' are not supported in extensions; declare the field in the '@Spreadable' type"
    }
  }
}

extension DeclGroupSyntax {
  fileprivate var genericParameterClause: GenericParameterClauseSyntax? {
    self.as(StructDeclSyntax.self)?.genericParameterClause
      ?? self.as(ClassDeclSyntax.self)?.genericParameterClause
      ?? self.as(EnumDeclSyntax.self)?.genericParameterClause
  }
}

extension TypeSyntax {
  fileprivate func mentions(_ names: Set<String>) -> Bool {
    tokens(viewMode: .sourceAccurate).contains {
      if case let .identifier(name) = $0.tokenKind {
        return names.contains(name)
      }
      return false
    }
  }
}
