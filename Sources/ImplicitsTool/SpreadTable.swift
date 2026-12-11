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
    var hasUnknownNested = false
  }

  enum FlattenResult {
    case unknownType
    case cycle([String])
    case keys([ImplicitKey], duplicates: [ImplicitKey])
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
    var found: [(TypeID, SyntaxTree<Syntax>.TypeDecl)] = []
    for file in files {
      for entity in file {
        collect(entity, module: module, path: [], into: &found)
      }
    }
    let known = Set(found.map(\.0))
    var table = SpreadTable(module: module)
    for (id, type) in found where type.attributes.contains(where: \.isSpreadable) {
      table.fill(id, type, known: known, diagnostics: &diagnostics)
    }
    return table
  }

  /// Adds already flattened entries of dependencies; local types win.
  mutating func merge(_ spreadables: [ImplicitModuleInterface.Spreadable]) {
    for spreadable in spreadables {
      guard let id = TypeID(qualified: spreadable.type), types[id] == nil else { continue }
      types[id] = Entry(keys: spreadable.keys)
    }
  }

  /// Flattened keys of `localTypes` for the module interface; types whose
  /// spread is invalid are left out, the spread site reports them.
  func exported(
    _ localTypes: some Sequence<TypeID>
  ) -> [ImplicitModuleInterface.Spreadable] {
    localTypes.sorted { $0.qualified < $1.qualified }.compactMap { id in
      guard case let .keys(keys, duplicates) = flatten(id), duplicates.isEmpty else {
        return nil
      }
      return .init(type: id.qualified, keys: keys)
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
    var keys: [ImplicitKey] = []
    var seen = Set<ImplicitKey>()
    var duplicates: [ImplicitKey] = []
    var stack: [TypeID] = []
    func visit(_ id: TypeID) -> FlattenResult? {
      if let index = stack.firstIndex(of: id) {
        return .cycle((Array(stack[index...]) + [id]).map(\.pathDescription))
      }
      guard let entry = types[id], !entry.hasUnknownNested else { return .unknownType }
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
        if let failure = visit(nested) {
          return failure
        }
      }
      return nil
    }
    if let failure = visit(id) {
      return failure
    }
    return .keys(keys, duplicates: duplicates)
  }

  private func isModule(_ name: String) -> Bool {
    name == module || types.keys.contains { $0.module == name }
  }

  private static func collect<Syntax>(
    _ entity: SyntaxTree<Syntax>.TopLevelEntity,
    module: String,
    path: [String],
    into found: inout [(TypeID, SyntaxTree<Syntax>.TypeDecl)]
  ) {
    guard case let .declaration(.type(type)) = entity.value else { return }
    collect(type, module: module, path: path, into: &found)
  }

  private static func collect<Syntax>(
    _ type: SyntaxTree<Syntax>.TypeDecl,
    module: String,
    path: [String],
    into found: inout [(TypeID, SyntaxTree<Syntax>.TypeDecl)]
  ) {
    let id = TypeID(module: module, path: path + [type.name])
    found.append((id, type))
    for member in type.members {
      guard case let .declaration(.type(nested)) = member.value else { continue }
      collect(nested, module: module, path: id.path, into: &found)
    }
  }

  private mutating func fill<Syntax>(
    _ id: TypeID,
    _ type: SyntaxTree<Syntax>.TypeDecl,
    known: Set<TypeID>,
    diagnostics: inout Diagnostics<Syntax>
  ) {
    var entry = Entry()
    var diagnosed = false
    for member in type.members {
      guard case let .declaration(.variable(variable)) = member.value else { continue }
      for binding in variable.bindings {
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
          } else if binding.type != nil {
            entry.hasUnknownNested = true
          }
        }
      }
    }
    // An empty `@Spreadable` is rejected by the macro and stays out of the
    // table. A type whose only marker is an unsupported `@Given` is recorded
    // so the spread site does not also call the type unknown.
    let recorded = !entry.keys.isEmpty || !entry.nested.isEmpty
      || entry.hasUnknownNested || diagnosed
    if recorded {
      types[id] = entry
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
