// Copyright 2026 Yandex LLC. All rights reserved.

/// Keys that a `@Spread` of each `@Spreadable` type writes, read from the
/// same `@Given` markers that the `@Spreadable` macro expands, including `#if`
/// clauses. Types are found at top level, in other types, in extensions and
/// under `#if`.
///
/// A type is stored under its module and its declaration path (`Outer.Inner`),
/// without generic arguments. A spread names a type by the end of that path,
/// with or without the module; a name that matches several types is ambiguous.
struct SpreadTable<Syntax> {
  struct TypeID: Hashable {
    var module: String
    var path: [String]

    var qualified: String { ([module] + path).joined(separator: ".") }
  }

  struct Entry {
    var keys: [ImplicitKey] = []
    var visibility: Visibility = .public
    /// An internal type of a dependency: visible only in files that import
    /// its module with `@testable`.
    var isTestableOnly = false
  }

  enum Lookup {
    case keys([ImplicitKey])
    case unknown
    /// `candidates` are the declarations in this module.
    case ambiguous(candidates: [Syntax])
  }

  var module: String
  var types: [TypeID: Entry] = [:]
  /// Types that `#if` clauses declare with different fields.
  var conflicting: [TypeID: [Syntax]] = [:]

  /// Table of the module's own types with `dependencies` merged in.
  static func build(
    _ files: [[SyntaxTree<Syntax>.TopLevelEntity]],
    module: String,
    dependencies: [ImplicitModuleInterface],
    diagnostics: inout Diagnostics<Syntax>
  ) -> SpreadTable {
    var found: [Found] = []
    for entity in files.joined() {
      collect(entity, module: module, into: &found)
    }
    var table = SpreadTable(module: module)
    // Package types are in both lists and need no `@testable import`.
    let foreign = dependencies.flatMap { dependency in
      dependency.spreadables.map { ($0, false) } + dependency.testableSpreadables.map { ($0, true) }
    }
    for (spreadable, isTestableOnly) in foreign {
      let parts = spreadable.type.split(separator: ".").map(String.init)
      guard let first = parts.first, first != module else { continue }
      let id = TypeID(module: first, path: Array(parts.dropFirst()))
      if isTestableOnly, table.types[id] != nil { continue }
      table.types[id] = Entry(keys: spreadable.keys, isTestableOnly: isTestableOnly)
    }
    let wrappers = SyntaxTree<Syntax>.propertyWrapperNames(in: files)
    var declarations: [TypeID: [Syntax]] = [:]
    for type in found where type.type.attributes.contains(where: \.isSpreadable) {
      let previous = table.types[type.id]
      table.fill(type, wrappers: wrappers, diagnostics: &diagnostics)
      declarations[type.id, default: []].append(type.syntax)
      if let previous, Set(previous.keys) != Set(table.types[type.id]?.keys ?? []) {
        table.conflicting[type.id] = []
      }
    }
    for id in table.conflicting.keys {
      table.conflicting[id] = declarations[id]
    }
    return table
  }

  /// Keys of this module's types that `isIncluded` accepts, for the module
  /// interface.
  func exported(
    where isIncluded: (Visibility) -> Bool
  ) -> [ImplicitModuleInterface.Spreadable] {
    types.filter {
      $0.key.module == module && conflicting[$0.key] == nil && isIncluded($0.value.visibility)
    }
    .map { .init(type: $0.key.qualified, keys: $0.value.keys) }
    .sorted { $0.type < $1.type }
  }

  /// Modules that `content` imports with `@testable`, including under `#if`.
  static func testableImports(of content: [SyntaxTree<Syntax>.TopLevelEntity]) -> Set<String> {
    content.reduce(into: []) { modules, entity in
      switch entity.value {
      case let .import(decl) where decl.isTestable:
        modules.insert(decl.moduleName)
      case let .ifConfig(config):
        modules.formUnion(testableImports(of: config.clauses.flatMap(\.body)))
      case .import, .declaration, .extension:
        break
      }
    }
  }

  /// `testableImports` are the modules of the file with the spread.
  func lookup(_ path: [String], testableImports: Set<String>) -> Lookup {
    let matches = types.filter { id, entry in
      !path.isEmpty && ([id.module] + id.path).suffix(path.count).elementsEqual(path)
        && (!entry.isTestableOnly || testableImports.contains(id.module))
    }.map(\.key)
    guard let id = matches.first else { return .unknown }
    if matches.count > 1 {
      return .ambiguous(candidates: matches.flatMap { conflicting[$0] ?? [] })
    }
    if let candidates = conflicting[id] {
      return .ambiguous(candidates: candidates)
    }
    return .keys(types[id]?.keys ?? [])
  }

  /// A type declaration with its effective visibility.
  private struct Found {
    var id: TypeID
    var type: SyntaxTree<Syntax>.TypeDecl
    var syntax: Syntax
    var visibility: Visibility
  }

  private static func collect(
    _ entity: SyntaxTree<Syntax>.TopLevelEntity,
    module: String,
    into found: inout [Found]
  ) {
    switch entity.value {
    case let .declaration(.type(type)):
      collect(
        type, syntax: entity.syntax, module: module, enclosing: [],
        enclosingVisibility: .public, defaultVisibility: .internal, into: &found
      )
    case let .extension(ext):
      guard let path = ext.extendedType.componentsWithoutGenerics() else { return }
      collect(
        members: ext.members, module: module, enclosing: path,
        enclosingVisibility: .public,
        defaultVisibility: ext.visibility == .default
          ? .internal : ext.visibility.extensionMemberVisibility(),
        into: &found
      )
    case let .ifConfig(config):
      for entity in config.clauses.flatMap(\.body) {
        collect(entity, module: module, into: &found)
      }
    case .declaration, .import:
      break
    }
  }

  private static func collect(
    _ type: SyntaxTree<Syntax>.TypeDecl,
    syntax: Syntax,
    module: String,
    enclosing: [String],
    enclosingVisibility: Visibility,
    defaultVisibility: Visibility,
    into found: inout [Found]
  ) {
    let own = type.visibility.ifDefault(use: defaultVisibility)
    let visibility = own.lessOrEqualVisible(than: enclosingVisibility)
      ? own : enclosingVisibility
    let path = enclosing + [type.name]
    found.append(.init(
      id: TypeID(module: module, path: path), type: type, syntax: syntax,
      visibility: visibility
    ))
    collect(
      members: type.members, module: module, enclosing: path,
      enclosingVisibility: visibility, defaultVisibility: .internal, into: &found
    )
  }

  private static func collect(
    members: SyntaxTree<Syntax>.MemberBlock,
    module: String,
    enclosing: [String],
    enclosingVisibility: Visibility,
    defaultVisibility: Visibility,
    into found: inout [Found]
  ) {
    for member in members {
      switch member.value {
      case let .declaration(.type(type)):
        collect(
          type, syntax: member.syntax, module: module, enclosing: enclosing,
          enclosingVisibility: enclosingVisibility,
          defaultVisibility: defaultVisibility, into: &found
        )
      case let .ifConfig(ifConfig):
        collect(
          members: ifConfig.clauses.flatMap(\.body), module: module, enclosing: enclosing,
          enclosingVisibility: enclosingVisibility,
          defaultVisibility: defaultVisibility, into: &found
        )
      case .declaration, .initializer:
        break
      }
    }
  }

  /// An empty `@Spreadable` stays out of the table and is reported with the
  /// same text as the macro. A type whose only marker has an unsupported
  /// argument is recorded, so its spread sites do not call it unknown.
  private mutating func fill(
    _ found: Found, wrappers: Set<String>, diagnostics: inout Diagnostics<Syntax>
  ) {
    var entry = Entry(visibility: found.visibility)
    var diagnosed = false
    fill(
      members: found.type.members, condition: nil, wrappers: wrappers, into: &entry,
      diagnosed: &diagnosed, diagnostics: &diagnostics
    )
    if entry.keys.isEmpty, !diagnosed {
      diagnostics.diagnose(
        .init(value: "'@Spreadable' type '\(found.type.name)' has no '@Given' fields"),
        at: found.syntax
      )
    } else {
      types[found.id] = entry
    }
  }

  /// A marker under `#if` with an unresolved `condition` is an error, as an
  /// `@Implicit` declaration there is; its key is still read so the error
  /// does not repeat at spread sites.
  private func fill(
    members: SyntaxTree<Syntax>.MemberBlock,
    condition: Syntax?,
    wrappers: Set<String>,
    into entry: inout Entry,
    diagnosed: inout Bool,
    diagnostics: inout Diagnostics<Syntax>
  ) {
    for member in members {
      switch member.value {
      case let .declaration(.variable(variable)):
        guard let given = variable.attributes.first(where: \.isGiven) else { continue }
        for binding in variable.bindings {
          if let condition {
            diagnostics.diagnose(.noMutationInIfConfig, at: binding.syntax)
            diagnostics.note(.unresolvedIfConfigCondition, at: condition)
          }
          if variable.attributes.isMarker(\.isGiven, precededByWrapperIn: wrappers) {
            diagnostics.diagnose(.givenMustBeOutermost, at: binding.syntax)
          }
          let arguments = given.arguments ?? []
          if arguments.isEmpty {
            // Without a written type the macro reports the error.
            if let type = binding.type, !entry.keys.contains(.type(type.description)) {
              entry.keys.append(.type(type.description))
            }
          } else if arguments.count == 1, case let .keyed(path) = arguments[0].value.value {
            let key = ImplicitKey.keyPath(path.joined(separator: "."))
            if !entry.keys.contains(key) {
              entry.keys.append(key)
            }
          } else {
            diagnostics.diagnose(
              "'@Given' argument must be a key path: '@Given(\\.key)'", at: binding.syntax
            )
            diagnosed = true
          }
        }
      case let .ifConfig(ifConfig):
        for (condition, body) in ifConfig.clausesWithConditions(fallback: member.syntax) {
          fill(
            members: body, condition: condition, wrappers: wrappers, into: &entry,
            diagnosed: &diagnosed, diagnostics: &diagnostics
          )
        }
      case .declaration, .initializer:
        break
      }
    }
  }
}
