// Copyright 2026 Yandex LLC. All rights reserved.

/// Keys that a `@Spread` of each `@Spreadable` type writes, read from the
/// same markers that the `@Spreadable` macro expands: `@Given` fields of the
/// type's own body, including `#if` clauses, and nested `@Spread` fields.
/// Types are found at top level, in other types, in extensions and under
/// `#if`.
///
/// A type is stored under its module and its declaration path (`Outer.Inner`),
/// without generic arguments. A spread names a type by the end of that path,
/// with or without the module; a name that matches several types is ambiguous.
struct SpreadTable<Syntax> {
  struct TypeID: Hashable {
    var module: String
    var path: [String]

    var qualified: String { ([module] + path).joined(separator: ".") }
    var pathDescription: String { path.joined(separator: ".") }
  }

  /// A `@Spread` field: the written type, its declaration path, and the
  /// modules that the field's file imports with `@testable`.
  struct Nested {
    var name: String
    var path: [String]
    var syntax: Syntax
    var testableImports: Set<String>
  }

  struct Entry {
    var keys: [ImplicitKey] = []
    var nested: [Nested] = []
    var visibility: Visibility = .public
    /// An internal type of a dependency: visible only in files that import
    /// its module with `@testable`.
    var isTestableOnly = false

    func hasSameSpread(as other: Entry) -> Bool {
      Set(keys) == Set(other.keys) && Set(nested.map(\.path)) == Set(other.nested.map(\.path))
    }
  }

  enum Lookup {
    case unknown
    /// `nested` names the nested type that is ambiguous; `candidates` are
    /// the declarations in this module.
    case ambiguous(nested: String?, candidates: [Syntax])
    case cycle([String])
    case keys([ImplicitKey], duplicates: [ImplicitKey], unknownNested: [String])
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
    for file in files {
      var fileFound: [Found] = []
      for entity in file {
        collect(entity, module: module, into: &fileFound)
      }
      let imports = testableImports(of: file)
      found += fileFound.map { var type = $0; type.testableImports = imports; return type }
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
    let spreadables = found.filter { $0.type.attributes.contains(where: \.isSpreadable) }
    var declarations: [TypeID: [Syntax]] = [:]
    for type in spreadables {
      let previous = table.types[type.id]
      table.fill(type, wrappers: wrappers, diagnostics: &diagnostics)
      declarations[type.id, default: []].append(type.syntax)
      if let previous, let current = table.types[type.id], !previous.hasSameSpread(as: current) {
        table.conflicting[type.id] = []
      }
    }
    for id in table.conflicting.keys {
      table.conflicting[id] = declarations[id]
    }
    var diagnosed = Set<TypeID>()
    for type in spreadables where diagnosed.insert(type.id).inserted {
      table.diagnoseStructure(type.id, at: type.syntax, diagnostics: &diagnostics)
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
    .compactMap { id, _ in
      guard case let .keys(keys, [], []) = flatten(id) else { return nil }
      return .init(type: id.qualified, keys: keys)
    }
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
    switch resolve(path, testableImports: testableImports) {
    case let .found(id): flatten(id)
    case let .ambiguous(candidates): .ambiguous(nested: nil, candidates: candidates)
    case .unknown: .unknown
    }
  }

  private enum Resolution {
    case found(TypeID)
    case ambiguous(candidates: [Syntax])
    case unknown
  }

  private func resolve(_ path: [String], testableImports: Set<String>) -> Resolution {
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
    return .found(id)
  }

  /// Keys of `id` and of its nested `@Spread` fields, depth first.
  private func flatten(_ id: TypeID) -> Lookup {
    var keys: [ImplicitKey] = []
    var seen = Set<ImplicitKey>()
    var duplicates: [ImplicitKey] = []
    var unknown: [String] = []
    var stack: [TypeID] = []
    func visit(_ id: TypeID) -> Lookup? {
      if let index = stack.firstIndex(of: id) {
        return .cycle((stack[index...] + [id]).map(\.pathDescription))
      }
      guard let entry = types[id] else { return nil }
      stack.append(id)
      defer { stack.removeLast() }
      for key in entry.keys {
        if seen.insert(key).inserted {
          keys.append(key)
        } else {
          duplicates.append(key)
        }
      }
      for nested in entry.nested {
        switch resolve(nested.path, testableImports: nested.testableImports) {
        case let .found(nestedID):
          if let failure = visit(nestedID) { return failure }
        case .ambiguous:
          return .ambiguous(nested: nested.name, candidates: [])
        case .unknown:
          unknown.append(nested.name)
        }
      }
      return nil
    }
    return visit(id) ?? .keys(keys, duplicates: duplicates, unknownNested: unknown)
  }

  /// Reports a duplicate key, a cycle, or a nested type that is unknown or
  /// ambiguous on the type itself, so the owner module sees it without a
  /// spread site.
  private func diagnoseStructure(
    _ id: TypeID, at syntax: Syntax, diagnostics: inout Diagnostics<Syntax>
  ) {
    for nested in types[id]?.nested ?? [] {
      if case let .ambiguous(candidates) = resolve(
        nested.path, testableImports: nested.testableImports
      ) {
        diagnostics.diagnoseAmbiguousUse(of: nested.name, at: nested.syntax, candidates: candidates)
      }
    }
    switch flatten(id) {
    case let .cycle(path):
      diagnostics.diagnose(.cyclicSpread(path), at: syntax)
    case let .keys(_, duplicates, unknown):
      for type in unknown {
        diagnostics.diagnose(.notSpreadable(type), at: syntax)
      }
      for key in duplicates {
        diagnostics.diagnose(.duplicateSpreadKey(id.pathDescription, key), at: syntax)
      }
    case .unknown, .ambiguous:
      break
    }
  }

  /// A type declaration with its effective visibility.
  private struct Found {
    var id: TypeID
    var type: SyntaxTree<Syntax>.TypeDecl
    var syntax: Syntax
    var visibility: Visibility
    var testableImports: Set<String> = []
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
    var builder = EntryBuilder(
      entry: Entry(visibility: found.visibility), testableImports: found.testableImports
    )
    fill(
      members: found.type.members, clause: nil, wrappers: wrappers, into: &builder,
      diagnostics: &diagnostics
    )
    let entry = builder.entry
    if entry.keys.isEmpty, entry.nested.isEmpty, !builder.diagnosed {
      diagnostics.diagnose(
        .init(value: "'@Spreadable' type '\(found.type.name)' has no '@Given' or '@Spread' fields"),
        at: found.syntax
      )
    } else {
      types[found.id] = entry
    }
  }

  /// One key or nested type in two `#if` clauses of a type is not a
  /// duplicate: only one clause is compiled.
  private struct EntryBuilder {
    var entry: Entry
    var testableImports: Set<String>
    var diagnosed = false
    var clauses = 0
    var keyClauses: [ImplicitKey: Int?] = [:]
    var nestedClauses: [[String]: Int?] = [:]

    mutating func add(_ key: ImplicitKey, clause: Int?) {
      if let previous = keyClauses[key], let previous, let clause, previous != clause { return }
      keyClauses[key] = clause
      entry.keys.append(key)
    }

    mutating func add(_ nested: Nested, clause: Int?) {
      if let previous = nestedClauses[nested.path], let previous, let clause, previous != clause {
        return
      }
      nestedClauses[nested.path] = clause
      entry.nested.append(nested)
    }
  }

  /// A marker under `#if` with an unresolved condition is an error, as an
  /// `@Implicit` declaration there is; its key is still read so the error
  /// does not repeat at spread sites.
  private func fill(
    members: SyntaxTree<Syntax>.MemberBlock,
    clause: (number: Int, condition: Syntax)?,
    wrappers: Set<String>,
    into builder: inout EntryBuilder,
    diagnostics: inout Diagnostics<Syntax>
  ) {
    for member in members {
      switch member.value {
      case let .declaration(.variable(variable)):
        let given = variable.attributes.first(where: \.isGiven)
        let spreads = variable.attributes.contains(where: \.isSpread)
        guard given != nil || spreads else { continue }
        for binding in variable.bindings {
          if let clause {
            diagnostics.diagnose(.noMutationInIfConfig, at: binding.syntax)
            diagnostics.note(.unresolvedIfConfigCondition, at: clause.condition)
          }
          if variable.attributes.isMarker(\.isGiven, precededByWrapperIn: wrappers) {
            diagnostics.diagnose(.givenMustBeOutermost, at: binding.syntax)
          }
          if variable.attributes.isMarker(\.isSpread, precededByWrapperIn: wrappers) {
            diagnostics.diagnose(.spreadMustBeOutermost, at: binding.syntax)
          }
          if let given {
            let arguments = given.arguments ?? []
            if arguments.isEmpty {
              // Without a written type the macro reports the error.
              if let type = binding.type {
                builder.add(.type(type.description), clause: clause?.number)
              }
            } else if arguments.count == 1, case let .keyed(path) = arguments[0].value.value {
              builder.add(.keyPath(path.joined(separator: ".")), clause: clause?.number)
            } else {
              diagnostics.diagnose(
                "'@Given' argument must be a key path: '@Given(\\.key)'", at: binding.syntax
              )
              builder.diagnosed = true
            }
          }
          if spreads, let type = binding.type {
            let nested = Nested(
              name: type.description, path: type.componentsWithoutGenerics() ?? [],
              syntax: binding.syntax, testableImports: builder.testableImports
            )
            builder.add(nested, clause: clause?.number)
          }
        }
      case let .ifConfig(ifConfig):
        for (condition, body) in ifConfig.clausesWithConditions(fallback: member.syntax) {
          builder.clauses += 1
          fill(
            members: body, clause: (builder.clauses, condition), wrappers: wrappers,
            into: &builder, diagnostics: &diagnostics
          )
        }
      case .declaration, .initializer:
        break
      }
    }
  }
}
