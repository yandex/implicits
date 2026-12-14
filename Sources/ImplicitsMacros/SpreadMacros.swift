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
      members: declaration.memberBlock.members,
      genericParameters: genericParameters,
      aliases: typealiases(in: declaration.memberBlock.members)
    )
    if !emitted.hasMarker {
      throw SpreadError.emptySpreadable(type.trimmedDescription)
    }
    let lines = emitted.lines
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
        \(raw: lines.joined(separator: "\n"))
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
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    try requireSpreadableOwner(context, error: .spreadOutsideSpreadable)
    if let variable = declaration.as(VariableDeclSyntax.self),
       variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.lazy) }) {
      // Same as `@Given`: spreading the field would initialize it here.
      throw SpreadError.spreadIsLazy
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
    guard let attribute = attribute.as(AttributeSyntax.self) else { return false }
    return isMarker(attribute, SpreadName.spreadable)
  } ?? false
  if !isSpreadable {
    throw error
  }
}

private enum SpreadName {
  static let given = "Given"
  static let spread = "Spread"
  static let spreadable = "Spreadable"
  static let module = "Implicits"
}

private func isMarker(_ attribute: AttributeSyntax, _ name: String) -> Bool {
  let text = attribute.attributeName.trimmedDescription
  return text == name || text == "\(SpreadName.module).\(name)"
}

private func typealiases(in members: MemberBlockItemListSyntax) -> [String: TypeSyntax] {
  var aliases: [String: TypeSyntax] = [:]
  for member in members {
    guard let alias = member.decl.as(TypeAliasDeclSyntax.self) else { continue }
    aliases[alias.name.text] = alias.initializer.value
  }
  return aliases
}

private enum SpreadError: Error, CustomStringConvertible {
  case unsupportedDeclaration
  case givenNeedsType(String)
  case givenTypeIsGeneric(String)
  case spreadNeedsType(String)
  case spreadTypeIsGeneric(String)
  case emptySpreadable(String)
  case givenIsLazy
  case spreadIsLazy
  case markerIsAvailable(String, String)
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
    case .givenIsLazy:
      "'@Given' cannot be applied to a 'lazy' property: spread would initialize it at the spread site"
    case .spreadIsLazy:
      "'@Spread' cannot be applied to a 'lazy' property: spread would initialize it at the spread site"
    case let .markerIsAvailable(marker, name):
      "'@\(marker)' on '\(name)' has '@available' that the generated spread method cannot guarantee"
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
    members: MemberBlockItemListSyntax,
    genericParameters: Set<String>,
    aliases: [String: TypeSyntax]
  ) throws {
    for member in members {
      if let variable = member.decl.as(VariableDeclSyntax.self) {
        try collect(
          variable: variable, genericParameters: genericParameters, aliases: aliases
        )
      } else if let config = member.decl.as(IfConfigDeclSyntax.self) {
        try collect(config: config, genericParameters: genericParameters, aliases: aliases)
      }
    }
  }

  mutating func collect(
    config: IfConfigDeclSyntax,
    genericParameters: Set<String>,
    aliases: [String: TypeSyntax]
  ) throws {
    for clause in config.clauses {
      if let condition = clause.condition {
        lines.append("\(clause.poundKeyword.trimmedDescription) \(condition.trimmedDescription)")
      } else {
        lines.append(clause.poundKeyword.trimmedDescription)
      }
      guard let elements = clause.elements else { continue }
      switch elements {
      case let .decls(decls):
        try collect(members: decls, genericParameters: genericParameters, aliases: aliases)
      case let .statements(statements):
        for statement in statements {
          if let variable = statement.item.as(VariableDeclSyntax.self) {
            try collect(
              variable: variable, genericParameters: genericParameters, aliases: aliases
            )
          } else if let nested = statement.item.as(IfConfigDeclSyntax.self) {
            try collect(
              config: nested, genericParameters: genericParameters, aliases: aliases
            )
          }
        }
      default:
        break
      }
    }
    lines.append("#endif")
  }

  mutating func collect(
    variable: VariableDeclSyntax,
    genericParameters: Set<String>,
    aliases: [String: TypeSyntax]
  ) throws {
    let restricted = variable.attributes.contains { attribute in
      attribute.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "available"
    }
    for binding in variable.bindings {
      guard let id = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
      else { continue }
      let type = binding.typeAnnotation?.type
      var writes: [SpreadWrite] = []
      var gives = false
      var spreads = false
      for attribute in variable.attributes {
        guard let attribute = attribute.as(AttributeSyntax.self) else { continue }
        if isMarker(attribute, SpreadName.given) {
          gives = true
          if case let .argumentList(args) = attribute.arguments, let key = args.first {
            writes.append(.give(key: key.expression.trimmedDescription))
          } else {
            // A type key is the written type: the analyzer does not infer it.
            guard let type else { throw SpreadError.givenNeedsType(id) }
            if type.mentions(genericParameters, aliases: aliases) {
              throw SpreadError.givenTypeIsGeneric(id)
            }
            writes.append(.give(key: nil))
          }
        } else if isMarker(attribute, SpreadName.spread) {
          spreads = true
          guard let type else { throw SpreadError.spreadNeedsType(id) }
          if type.mentions(genericParameters, aliases: aliases) {
            throw SpreadError.spreadTypeIsGeneric(id)
          }
          writes.append(.spread)
        }
      }
      if restricted, gives || spreads {
        throw SpreadError.markerIsAvailable(gives ? SpreadName.given : SpreadName.spread, id)
      }
      guard !writes.isEmpty else { continue }
      hasMarker = true
      // A getter with both markers must be read once.
      let source: String
      if gives, spreads {
        lines.append("let _implicit_\(id) = self.\(id)")
        source = "_implicit_\(id)"
      } else {
        source = "self.\(id)"
      }
      for write in writes {
        switch write {
        case let .give(key?):
          lines.append("writer.give(\(source), \(key))")
        case .give(nil):
          lines.append("writer.give(\(source))")
        case .spread:
          lines.append("writer.spread(\(source))")
        }
      }
    }
  }
}

private enum SpreadWrite {
  case give(key: String?)
  case spread
}

extension DeclGroupSyntax {
  fileprivate var genericParameterClause: GenericParameterClauseSyntax? {
    self.as(StructDeclSyntax.self)?.genericParameterClause
      ?? self.as(ClassDeclSyntax.self)?.genericParameterClause
      ?? self.as(EnumDeclSyntax.self)?.genericParameterClause
  }
}

extension TypeSyntax {
  fileprivate func mentions(
    _ names: Set<String>, aliases: [String: TypeSyntax] = [:]
  ) -> Bool {
    mentions(names, aliases: aliases, seen: [])
  }

  private func mentions(
    _ names: Set<String>, aliases: [String: TypeSyntax], seen: Set<String>
  ) -> Bool {
    for token in tokens(viewMode: .sourceAccurate) {
      guard case let .identifier(name) = token.tokenKind else { continue }
      if names.contains(name) { return true }
      if let aliased = aliases[name], !seen.contains(name),
         aliased.mentions(names, aliases: aliases, seen: seen.union([name])) {
        return true
      }
    }
    return false
  }
}
