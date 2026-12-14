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
    in context: some MacroExpansionContext
  ) throws -> [ExtensionDeclSyntax] {
    if declaration.is(ProtocolDeclSyntax.self) || declaration.is(ActorDeclSyntax.self) {
      throw SpreadError.unsupportedDeclaration
    }
    let genericParameters = Set(
      declaration.genericParameterClause?.parameters.map(\.name.text) ?? []
    )
    var emitted = EmittedSpread()
    try emitted.collect(
      members: declaration.memberBlock.members, genericParameters: genericParameters
    )
    if !emitted.hasMarker {
      throw SpreadError.emptySpreadable(type.trimmedDescription)
    }
    let access = methodAccess(
      declaration.modifiers,
      extensionModifiers: context.lexicalContext.first?
        .as(ExtensionDeclSyntax.self)?.modifiers
    )
    let isMainActor = declaration.attributes.contains {
      $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "MainActor"
    }
    // A main-actor type reads its fields on the main actor (SE-0470).
    let conformance = isMainActor ? "@MainActor _ImplicitSpreadable" : "_ImplicitSpreadable"
    let ext: DeclSyntax = """
    extension \(type.trimmed): \(raw: conformance) {
      \(raw: access)func _implicitSpread(_ writer: _ImplicitSpreadWriter) {
        \(raw: emitted.lines.joined(separator: "\n"))
      }
    }
    """
    return [ext.cast(ExtensionDeclSyntax.self)]
  }
}

/// The witness must be as visible as the type: `public` for a public or open
/// type, `package` for a package one. A type without its own access level
/// takes the level of the extension it is declared in.
private func methodAccess(
  _ modifiers: DeclModifierListSyntax,
  extensionModifiers: DeclModifierListSyntax?
) -> String {
  func access(_ modifiers: DeclModifierListSyntax) -> String? {
    for modifier in modifiers {
      switch modifier.name.tokenKind {
      case .keyword(.public), .keyword(.open): return "public "
      case .keyword(.package): return "package "
      case .keyword(.internal), .keyword(.fileprivate), .keyword(.private): return ""
      default: continue
      }
    }
    return nil
  }
  return access(modifiers) ?? extensionModifiers.flatMap(access) ?? ""
}

/// `@Given` on a member: a marker read by `@Spreadable`. Rejects placements
/// that the generated conformance would silently skip. On a local variable
/// the name resolves to the `Given` property wrapper instead.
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
      throw SpreadError.lazy(SpreadName.given)
    }
    return []
  }
}

/// `@Spread` on a member: a marker read by `@Spreadable`. On a local
/// variable the name resolves to the `Spread` property wrapper instead.
public struct SpreadMemberMacro: PeerMacro {
  public static func expansion(
    of _: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    try requireSpreadableOwner(context, error: .spreadOutsideSpreadable)
    if let variable = declaration.as(VariableDeclSyntax.self),
       variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.lazy) }) {
      throw SpreadError.lazy(SpreadName.spread)
    }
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
  let isSpreadable = attributes?.contains { attribute in
    attribute.as(AttributeSyntax.self)?.attributeName.trimmedDescription
      == SpreadName.spreadable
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
  case spreadNeedsType(String)
  case spreadTypeIsGeneric(String)
  case emptySpreadable(String)
  case lazy(String)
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
    case let .spreadNeedsType(name):
      "'@Spread' on '\(name)' requires an explicit type: '@Spread var \(name): T'"
    case let .spreadTypeIsGeneric(name):
      "'@Spread' on '\(name)' has a generic parameter type; spread a concrete type"
    case let .lazy(marker):
      "'@\(marker)' cannot be applied to a 'lazy' property: spread would initialize it at the spread site"
    case .givenOutsideSpreadable:
      "'@Given' works only inside a '@Spreadable' type"
    case .spreadOutsideSpreadable:
      "'@Spread' on a property works only inside a '@Spreadable' type; to spread a value into the scope, use '@Spread' on a local variable"
    case .markerInExtension:
      "'@Given' and '@Spread' are not supported in extensions; declare the field in the '@Spreadable' type"
    case let .emptySpreadable(name):
      "'@Spreadable' type '\(name)' has no '@Given' or '@Spread' fields"
    }
  }
}

/// Writes collected while walking a `@Spreadable` body, including fields
/// nested in `#if` / `#elseif` / `#else`.
private struct EmittedSpread {
  var lines: [String] = []
  var hasMarker = false

  mutating func collect(
    members: MemberBlockItemListSyntax, genericParameters: Set<String>
  ) throws {
    for member in members {
      if let variable = member.decl.as(VariableDeclSyntax.self) {
        try collect(variable: variable, genericParameters: genericParameters)
      } else if let config = member.decl.as(IfConfigDeclSyntax.self) {
        try collect(config: config, genericParameters: genericParameters)
      }
    }
  }

  mutating func collect(
    config: IfConfigDeclSyntax, genericParameters: Set<String>
  ) throws {
    for clause in config.clauses {
      if let condition = clause.condition {
        lines.append("\(clause.poundKeyword.trimmedDescription) \(condition.trimmedDescription)")
      } else {
        lines.append(clause.poundKeyword.trimmedDescription)
      }
      if case let .decls(decls) = clause.elements {
        try collect(members: decls, genericParameters: genericParameters)
      }
    }
    lines.append("#endif")
  }

  mutating func collect(
    variable: VariableDeclSyntax, genericParameters: Set<String>
  ) throws {
    let attributes = variable.attributes.compactMap { $0.as(AttributeSyntax.self) }
    let given = attributes.first { $0.attributeName.trimmedDescription == SpreadName.given }
    let spreads = attributes.contains { $0.attributeName.trimmedDescription == SpreadName.spread }
    guard given != nil || spreads else { return }
    for binding in variable.bindings {
      guard let id = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
      else { continue }
      hasMarker = true
      let type = binding.typeAnnotation?.type
      // A getter with both markers must be read once.
      var source = "self.\(id)"
      if given != nil, spreads {
        lines.append("let _implicit_\(id) = self.\(id)")
        source = "_implicit_\(id)"
      }
      if let given {
        if case let .argumentList(args) = given.arguments, let key = args.first {
          lines.append("writer.give(\(source), \(key.expression.trimmedDescription))")
        } else {
          // A type key is the written type: the analyzer does not infer it.
          guard let type else { throw SpreadError.givenNeedsType(id) }
          if type.mentions(genericParameters) {
            throw SpreadError.givenTypeIsGeneric(id)
          }
          lines.append("writer.give(\(source))")
        }
      }
      if spreads {
        guard let type else { throw SpreadError.spreadNeedsType(id) }
        if type.mentions(genericParameters) {
          throw SpreadError.spreadTypeIsGeneric(id)
        }
        lines.append("writer.spread(\(source))")
      }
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
    tokens(viewMode: .sourceAccurate).contains { token in
      if case let .identifier(name) = token.tokenKind { names.contains(name) } else { false }
    }
  }
}
