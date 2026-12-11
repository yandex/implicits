// Copyright 2026 Yandex LLC. All rights reserved.

/// Keys that a `@Spread` of each `@Spreadable` type writes, read from the
/// same markers that the `@Spreadable` macro expands: `@Given` fields of the
/// type's own body and nested `@Spread` fields. Extensions are not read,
/// the macros reject markers there.
///
/// A type is stored under its module and its declaration path (`Outer.Inner`),
/// without generic arguments. A specialization such as `Box<Int>` resolves to
/// that declaration. Two public types with the same path in different modules
/// stay separate; an unqualified use that matches more than one is ambiguous.
struct SpreadTable: Sendable {
  struct TypeID: Hashable, Sendable {
    var module: String
    var path: [String]

    var qualified: String { ([module] + path).joined(separator: ".") }
    var pathDescription: String { path.joined(separator: ".") }

    init(module: String, path: [String]) {
      self.module = module
      self.path = path
    }

    init?(qualified: String) {
      let parts = qualified.split(separator: ".").map(String.init)
      guard let module = parts.first, parts.count >= 2 else { return nil }
      self.module = module
      path = Array(parts.dropFirst())
    }
  }

  /// `import Module` has an empty path. `import struct Module.Graph` has
  /// path `["Graph"]`.
  struct Import: Sendable, Equatable {
    var module: String
    var path: [String]
  }

  enum Lookup {
    case found(TypeID)
    case unknown
    case ambiguous([TypeID])
  }

  struct Entry: Sendable {
    var keys: [ImplicitKey] = []
    var nested: [TypeID] = []
    /// Written types of `@Spread` fields that name no declaration here.
    var unknownNested: [String] = []
    /// Errors of this type, carried to another module. Empty when `keys` is
    /// the flattened spread.
    var failures: [String] = []
  }

  enum FlattenResult {
    case unknownType
    case cycle([String])
    case failed([String])
    case keys([ImplicitKey], duplicates: [ImplicitKey], unknownNested: [String])
  }

  /// Module whose source this table was built from. Dependency entries keep
  /// their own module on `TypeID`.
  var module: String = ""
  var types: [TypeID: Entry] = [:]

  static func build<Syntax>(
    _ files: [[SyntaxTree<Syntax>.TopLevelEntity]],
    module: String,
    diagnostics: inout Diagnostics<Syntax>
  ) -> SpreadTable {
    var found: [(TypeID, SyntaxTree<Syntax>.TypeDecl, Syntax)] = []
    for file in files {
      for entity in file {
        collect(entity, module: module, path: [], into: &found)
      }
    }
    let known = Set(found.map(\.0))
    let wrappers = propertyWrapperNames(in: files)
    var table = SpreadTable(module: module)
    for (id, type, _) in found where type.attributes.contains(where: \.isSpreadable) {
      table.fill(
        id, type, known: known, wrappers: wrappers, diagnostics: &diagnostics
      )
    }
    for (id, type, syntax) in found where type.attributes.contains(where: \.isSpreadable) {
      if precededByForeignWrapper(
        type.attributes, marker: \.isSpreadable, wrappers: wrappers
      ) {
        diagnostics.diagnose(
          .init(value: Self.mustBeOutermostMessage(ImplicitKeyword.Annotation.spreadable)),
          at: syntax
        )
      }
      table.diagnoseStructure(id, name: type.name, at: syntax, diagnostics: &diagnostics)
    }
    return table
  }

  /// Names of `@propertyWrapper` types declared in these files. `@Implicit`
  /// is always included: its declaration is in the library, not here.
  static func propertyWrapperNames<Syntax>(
    in files: [[SyntaxTree<Syntax>.TopLevelEntity]]
  ) -> Set<String> {
    var names: Set<String> = [ImplicitKeyword.Annotation.implicit]
    for file in files {
      for entity in file {
        guard case let .declaration(.type(type)) = entity.value else { continue }
        collectPropertyWrappers(type, into: &names)
      }
    }
    return names
  }

  /// Adds already flattened entries of dependencies; local types win.
  mutating func merge(_ spreadables: [ImplicitModuleInterface.Spreadable]) {
    for spreadable in spreadables {
      guard let id = TypeID(qualified: spreadable.type), types[id] == nil else { continue }
      types[id] = Entry(keys: spreadable.keys, failures: spreadable.failures)
    }
  }

  /// Flattened keys of `localTypes` for the module interface. An invalid
  /// spread is exported with its diagnostic text, so another module reports
  /// the duplicate or the cycle instead of an unknown type.
  func exported(
    _ localTypes: some Sequence<TypeID>
  ) -> [ImplicitModuleInterface.Spreadable] {
    localTypes.sorted { $0.qualified < $1.qualified }.compactMap { id in
      switch flatten(id) {
      case let .keys(keys, duplicates, unknown) where duplicates.isEmpty && unknown.isEmpty:
        return .init(type: id.qualified, keys: keys)
      case let .failed(messages):
        return .init(type: id.qualified, keys: [], failures: messages)
      case let .cycle(path):
        return .init(type: id.qualified, keys: [], failures: [Self.cyclicSpreadMessage(path)])
      case let .keys(_, duplicates, unknown):
        let failures = duplicates.map { Self.duplicateSpreadKeyMessage(id.pathDescription, $0) }
          + unknown.map { Self.notSpreadableMessage($0) }
        return .init(type: id.qualified, keys: [], failures: failures)
      case .unknownType:
        return nil
      }
    }
  }

  func resolve(_ components: [String], imports: [Import]) -> Lookup {
    if components.isEmpty { return .unknown }
    if components.count >= 2, isModule(components[0]) {
      let id = TypeID(module: components[0], path: Array(components.dropFirst()))
      if types[id] != nil { return .found(id) }
    }
    let matches = types.keys.filter { $0.path == components }
    if let local = matches.first(where: { $0.module == module }) {
      return .found(local)
    }
    let foreign = matches.filter { $0.module != module }
    if foreign.isEmpty { return .unknown }
    if foreign.count == 1, let only = foreign.first { return .found(only) }

    let explicit = foreign.filter { id in
      imports.contains { $0.module == id.module && !$0.path.isEmpty && $0.path == id.path }
    }
    if explicit.count == 1, let only = explicit.first { return .found(only) }
    if explicit.count > 1 { return .ambiguous(explicit) }

    let importedModules = Set(imports.filter { $0.path.isEmpty }.map(\.module))
    let imported = foreign.filter { importedModules.contains($0.module) }
    if imported.count == 1, let only = imported.first { return .found(only) }
    return .ambiguous(imported.isEmpty ? foreign : imported)
  }

  func flatten(_ id: TypeID) -> FlattenResult {
    guard let root = types[id] else { return .unknownType }
    if !root.failures.isEmpty { return .failed(root.failures) }
    var keys: [ImplicitKey] = []
    var seen = Set<ImplicitKey>()
    var duplicates: [ImplicitKey] = []
    var unknown: [String] = []
    var stack: [TypeID] = []
    func visit(_ id: TypeID) -> [String]? {
      if let index = stack.firstIndex(of: id) {
        return (Array(stack[index...]) + [id]).map(\.pathDescription)
      }
      guard let entry = types[id] else {
        unknown.append(id.pathDescription)
        return nil
      }
      unknown.append(contentsOf: entry.unknownNested)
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
        if let cycle = visit(nested) {
          return cycle
        }
      }
      return nil
    }
    if let cycle = visit(id) {
      return .cycle(cycle)
    }
    return .keys(keys, duplicates: duplicates, unknownNested: unknown)
  }

  private func isModule(_ name: String) -> Bool {
    name == module || types.keys.contains { $0.module == name }
  }

  private static func collect<Syntax>(
    _ entity: SyntaxTree<Syntax>.TopLevelEntity,
    module: String,
    path: [String],
    into found: inout [(TypeID, SyntaxTree<Syntax>.TypeDecl, Syntax)]
  ) {
    guard case let .declaration(.type(type)) = entity.value else { return }
    collect(type, syntax: entity.syntax, module: module, path: path, into: &found)
  }

  private static func collect<Syntax>(
    _ type: SyntaxTree<Syntax>.TypeDecl,
    syntax: Syntax,
    module: String,
    path: [String],
    into found: inout [(TypeID, SyntaxTree<Syntax>.TypeDecl, Syntax)]
  ) {
    let id = TypeID(module: module, path: path + [type.name])
    found.append((id, type, syntax))
    for member in type.members {
      guard case let .declaration(.type(nested)) = member.value else { continue }
      collect(nested, syntax: member.syntax, module: module, path: id.path, into: &found)
    }
  }

  private static func collectPropertyWrappers<Syntax>(
    _ type: SyntaxTree<Syntax>.TypeDecl,
    into names: inout Set<String>
  ) {
    if type.attributes.contains(where: {
      $0.simpleIdentifier == ImplicitKeyword.SwiftAttribute.propertyWrapper
    }) {
      names.insert(type.name)
    }
    for member in type.members {
      guard case let .declaration(.type(nested)) = member.value else { continue }
      collectPropertyWrappers(nested, into: &names)
    }
  }

  private static func precededByForeignWrapper<Syntax>(
    _ attributes: SyntaxTree<Syntax>.Attributes,
    marker: (SyntaxTree<Syntax>.Attribute) -> Bool,
    wrappers: Set<String>
  ) -> Bool {
    guard let index = attributes.firstIndex(where: marker) else { return false }
    return attributes[..<index].contains { $0.isForeignPropertyWrapper(wrappers) }
  }

  private mutating func fill<Syntax>(
    _ id: TypeID,
    _ type: SyntaxTree<Syntax>.TypeDecl,
    known: Set<TypeID>,
    wrappers: Set<String>,
    diagnostics: inout Diagnostics<Syntax>
  ) {
    var entry = Entry()
    var diagnosed = false
    for member in type.members {
      guard case let .declaration(.variable(variable)) = member.value else { continue }
      let marked = variable.attributes.contains { $0.isGiven || $0.isSpread }
      let restricted = variable.attributes.contains {
        $0.simpleIdentifier == ImplicitKeyword.SwiftAttribute.available
      }
      for binding in variable.bindings {
        if Self.precededByForeignWrapper(
          variable.attributes, marker: \.isGiven, wrappers: wrappers
        ) {
          diagnostics.diagnose(
            .init(value: Self.mustBeOutermostMessage(ImplicitKeyword.Annotation.given)),
            at: binding.syntax
          )
        }
        if Self.precededByForeignWrapper(
          variable.attributes, marker: \.isSpread, wrappers: wrappers
        ) {
          diagnostics.diagnose(
            .init(value: Self.mustBeOutermostMessage(ImplicitKeyword.Annotation.spread)),
            at: binding.syntax
          )
        }
        if marked, restricted {
          let marker = variable.attributes.contains(where: \.isGiven)
            ? ImplicitKeyword.Annotation.given
            : ImplicitKeyword.Annotation.spread
          let message = Self.availableMarkerMessage(marker, binding.identifierText)
          diagnostics.diagnose(.init(value: message), at: binding.syntax)
          entry.failures.append(message)
          diagnosed = true
          continue
        }
        if let given = variable.attributes.first(where: \.isGiven) {
          if record(given, binding: binding, into: &entry, diagnostics: &diagnostics) {
            diagnosed = true
          }
        }
        if variable.attributes.contains(where: \.isSpread) {
          if let nested = binding.type?.spreadDeclarationPath(),
             let nestedID = resolveNested(
               nested, enclosing: id.path, module: id.module, known: known
             ) {
            entry.nested.append(nestedID)
          } else if let written = binding.type {
            entry.unknownNested.append(written.description)
          }
        }
      }
    }
    // An empty `@Spreadable` stays out of the table; `diagnoseStructure`
    // reports it with the same text as the macro. A type whose only marker
    // is an unsupported `@Given` is recorded so the spread site does not
    // also call the type unknown.
    let recorded = !entry.keys.isEmpty || !entry.nested.isEmpty
      || !entry.unknownNested.isEmpty || !entry.failures.isEmpty || diagnosed
    if recorded {
      types[id] = entry
    }
  }

  /// Reports an empty graph, a duplicate key, or a cycle on the type itself,
  /// so the owner module sees it without a spread site.
  private func diagnoseStructure<Syntax>(
    _ id: TypeID,
    name: String,
    at syntax: Syntax,
    diagnostics: inout Diagnostics<Syntax>
  ) {
    guard types[id] != nil else {
      diagnostics.diagnose(.init(value: Self.emptySpreadableMessage(name)), at: syntax)
      return
    }
    switch flatten(id) {
    case let .cycle(path):
      diagnostics.diagnose(.init(value: Self.cyclicSpreadMessage(path)), at: syntax)
    case let .keys(_, duplicates, _):
      for key in duplicates {
        diagnostics.diagnose(
          .init(value: Self.duplicateSpreadKeyMessage(id.pathDescription, key)),
          at: syntax
        )
      }
    case .unknownType, .failed:
      break
    }
  }

  /// Reports an unsupported `@Given` argument. Returns whether it did.
  private func record<Syntax>(
    _ given: SyntaxTree<Syntax>.Attribute,
    binding: SyntaxTree<Syntax>.VariableDecl.Binding,
    into entry: inout Entry,
    diagnostics: inout Diagnostics<Syntax>
  ) -> Bool {
    let arguments = given.arguments ?? []
    if arguments.isEmpty {
      if let type = binding.type {
        entry.keys.append(.type(type.description))
      }
      return false
    }
    if arguments.count == 1, case let .keyed(path) = arguments[0].value.value {
      entry.keys.append(.keyPath(path.joined(separator: ".")))
      return false
    }
    diagnostics.diagnose(Self.unsupportedGivenArgument, at: binding.syntax)
    return true
  }

  /// `Inner` written inside `Outer` is `Outer.Inner`; a single component also
  /// sees enclosing types and then a top-level type in the same module.
  private func resolveNested(
    _ components: [String],
    enclosing: [String],
    module: String,
    known: Set<TypeID>
  ) -> TypeID? {
    guard !components.isEmpty else { return nil }
    for dropped in 0...enclosing.count {
      let path = Array(enclosing.dropLast(dropped)) + components
      let id = TypeID(module: module, path: path)
      if known.contains(id) { return id }
    }
    return nil
  }

  private static var unsupportedGivenArgument: DiagnosticMessage {
    "'@Given' argument must be a key path: '@Given(\\.key)'"
  }

  static func notSpreadableMessage(_ type: String) -> String {
    "Type '\(type)' is not '@Spreadable' or has no '@Given' fields"
  }

  static func cyclicSpreadMessage(_ path: [String]) -> String {
    "Cyclic spread: \(path.joined(separator: " -> "))"
  }

  static func duplicateSpreadKeyMessage(_ type: String, _ key: ImplicitKey) -> String {
    "Spread of '\(type)' provides '\(key.descriptionForDiagnostics)' more than once"
  }

  static func emptySpreadableMessage(_ type: String) -> String {
    "'@Spreadable' type '\(type)' has no '@Given' or '@Spread' fields"
  }

  static func availableMarkerMessage(_ marker: String, _ name: String) -> String {
    "'@\(marker)' on '\(name)' has '@available' that the generated spread method cannot guarantee"
  }

  static func mustBeOutermostMessage(_ marker: String) -> String {
    "'@\(marker)' must be outermost"
  }
}

extension SyntaxTree.VariableDecl.Binding {
  fileprivate var identifierText: String {
    if case let .identifier(name) = self.name { return name }
    return "_"
  }
}

extension SyntaxTree.TypeModel {
  /// Declaration path of a spread type: generic arguments are dropped, so
  /// `Box<Int>` and `Outer.Inner<T>` name the same declarations as `Box` and
  /// `Outer.Inner`. Optionals and other type forms are not declarations.
  func spreadDeclarationPath() -> [String]? {
    switch self {
    case let .generic(base, _):
      return base.spreadDeclarationPath()
    case let .identifier(identifier):
      return [identifier]
    case let .member(chain):
      var members = [String]()
      for member in chain {
        guard let part = member.spreadDeclarationPath() else { return nil }
        members += part
      }
      return members.isEmpty ? nil : members
    default:
      return nil
    }
  }
}
