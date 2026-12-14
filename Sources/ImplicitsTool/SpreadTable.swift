// Copyright 2026 Yandex LLC. All rights reserved.

/// Keys that a `@Spread` of each `@Spreadable` type writes, read from the
/// same markers that the `@Spreadable` macro expands: `@Given` fields of the
/// type's own body, including `#if` clauses, and nested `@Spread` fields.
/// Types are found at top level, in other types, in extensions and under
/// `#if`. Members of extensions are not read, the macros reject markers there.
///
/// A type is stored under its module and its declaration path (`Outer.Inner`),
/// without generic arguments. A specialization such as `Box<Int>` resolves to
/// that declaration. Two public types with the same path in different modules
/// stay separate; an unqualified use that matches more than one is ambiguous.
/// A `private` or `fileprivate` type is also keyed by its file and is not
/// exported; an internal one is exported for `@testable import` only.
struct SpreadTable: Sendable {
  struct TypeID: Hashable, Sendable {
    var module: String
    var path: [String]
    /// File of a `private` or `fileprivate` type; nil otherwise.
    var file: String?

    var qualified: String { ([module] + path).joined(separator: ".") }
    var pathDescription: String { path.joined(separator: ".") }

    init(module: String, path: [String], file: String? = nil) {
      self.module = module
      self.path = path
      self.file = file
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
    var testable = false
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
    /// Effective visibility; an internal type of another module is seen
    /// only through `@testable import`.
    var visibility: Visibility = .public

    var isTestableOnly: Bool { visibility.lessOrEqualVisible(than: .internal) }

    func hasSameSpread(as other: Entry) -> Bool {
      Set(keys) == Set(other.keys) && Set(nested) == Set(other.nested)
        && Set(unknownNested) == Set(other.unknownNested) && failures == other.failures
    }
  }

  /// Where a spread or a nested `@Spread` field names its type.
  struct Site {
    var enclosing: [String] = []
    var file: String?
    var imports: [Import] = []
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
  /// Every type declared in this module, `@Spreadable` or not: a local type
  /// shadows an imported one with the same name.
  var declared: Set<TypeID> = []

  /// Table of the module's own types with `dependencies` merged in, and the
  /// declarations of each type that `#if` clauses declare with different
  /// fields: a spread of such a type is ambiguous.
  static func build<Syntax>(
    _ files: [(name: String, content: [SyntaxTree<Syntax>.TopLevelEntity])],
    module: String,
    dependencies: [ImplicitModuleInterface] = [],
    diagnostics: inout Diagnostics<Syntax>
  ) -> (table: SpreadTable, ambiguous: [TypeID: [Syntax]]) {
    var found: [Found<Syntax>] = []
    for file in files {
      let site = Site(file: file.name, imports: imports(of: file.content))
      for entity in file.content {
        collect(entity, module: module, site: site, into: &found)
      }
    }
    let wrappers = propertyWrapperNames(in: files.map(\.content))
    var table = SpreadTable(module: module)
    table.declared = Set(found.map(\.id))
    table.merge(dependencies.flatMap(\.spreadables), visibility: .public)
    table.merge(dependencies.flatMap(\.testableSpreadables), visibility: .internal)
    let spreadables = found.filter { $0.type.attributes.contains(where: \.isSpreadable) }
    var declarations: [TypeID: [Syntax]] = [:]
    var ambiguous: [TypeID: [Syntax]] = [:]
    var nestedFields: [(type: TypeID, syntax: Syntax)] = []
    for type in spreadables {
      let previous = table.types[type.id]
      nestedFields += table.fill(type, wrappers: wrappers, diagnostics: &diagnostics)
      declarations[type.id, default: []].append(type.syntax)
      if let previous, let current = table.types[type.id], !previous.hasSameSpread(as: current) {
        ambiguous[type.id] = []
      }
    }
    for id in ambiguous.keys {
      ambiguous[id] = declarations[id]
      // Other modules see the error without the candidates.
      table.types[id]?.failures = [DiagnosticMessage.ambiguousUseOf(id.pathDescription).value]
    }
    // A nested `@Spread` field uses the type too.
    for field in nestedFields {
      if let candidates = ambiguous[field.type] {
        diagnostics.diagnoseAmbiguousUse(
          of: field.type.pathDescription, at: field.syntax, candidates: candidates
        )
      }
    }
    var diagnosed = Set<TypeID>()
    for type in spreadables {
      if precededByForeignWrapper(
        type.type.attributes, marker: \.isSpreadable, wrappers: wrappers
      ) {
        diagnostics.diagnose(
          .init(value: Self.mustBeOutermostMessage(ImplicitKeyword.Annotation.spreadable)),
          at: type.syntax
        )
      }
      if diagnosed.insert(type.id).inserted {
        table.diagnoseStructure(
          type.id, name: type.type.name, at: type.syntax, diagnostics: &diagnostics
        )
      }
    }
    return (table, ambiguous)
  }

  static func imports<Syntax>(
    of content: [SyntaxTree<Syntax>.TopLevelEntity]
  ) -> [Import] {
    content.flatMap { entity -> [Import] in
      switch entity.value {
      case let .import(decl):
        return [.init(
          module: decl.moduleName, path: decl.path,
          testable: decl.attributes.contains(where: \.isTestable)
        )]
      case let .ifConfig(config):
        return config.clauses.flatMap { imports(of: $0.body) }
      case .declaration, .extension:
        return []
      }
    }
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

  /// Adds already flattened entries of dependencies.
  mutating func merge(
    _ spreadables: [ImplicitModuleInterface.Spreadable], visibility: Visibility
  ) {
    for spreadable in spreadables {
      guard let id = TypeID(qualified: spreadable.type), id.module != module,
            types[id] == nil else { continue }
      types[id] = Entry(
        keys: spreadable.keys, failures: spreadable.failures, visibility: visibility
      )
    }
  }

  /// Flattened keys of this module's types that other modules can name, for
  /// the module interface. An invalid spread is exported with its diagnostic
  /// text, so another module reports the duplicate or the cycle instead of an
  /// unknown type.
  func exported(
    where isIncluded: (Visibility) -> Bool
  ) -> [ImplicitModuleInterface.Spreadable] {
    let local = types.filter {
      $0.key.module == module && $0.key.file == nil && isIncluded($0.value.visibility)
    }
    return local.sorted { $0.key.qualified < $1.key.qualified }.compactMap { id, _ in
      switch flatten(id) {
      case let .keys(keys, duplicates, unknown) where duplicates.isEmpty && unknown.isEmpty:
        return .init(type: id.qualified, keys: keys, failures: [])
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

  /// Resolves a written type like the compiler: a module-qualified name,
  /// then this module's types from the innermost enclosing type outwards
  /// (a `private` type only in its file), then imported types.
  func resolve(_ components: [String], at site: Site) -> Lookup {
    if components.isEmpty { return .unknown }
    if components.count >= 2, isModule(components[0]) {
      let id = TypeID(module: components[0], path: Array(components.dropFirst()))
      if types[id] != nil || declared.contains(id) { return .found(id) }
    }
    for dropped in 0...site.enclosing.count {
      let path = Array(site.enclosing.dropLast(dropped)) + components
      if let file = site.file {
        let id = TypeID(module: module, path: path, file: file)
        if declared.contains(id) { return .found(id) }
      }
      let id = TypeID(module: module, path: path)
      if declared.contains(id) { return .found(id) }
    }
    let imports = site.imports
    let testableModules = Set(imports.filter(\.testable).map(\.module))
    let foreign = types.filter { id, entry in
      id.module != module && id.path == components
        && (!entry.isTestableOnly || testableModules.contains(id.module))
    }.map(\.key)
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
    var nestedFailures: [String] = []
    var stack: [TypeID] = []
    func visit(_ id: TypeID) -> [String]? {
      if let index = stack.firstIndex(of: id) {
        return (Array(stack[index...]) + [id]).map(\.pathDescription)
      }
      guard let entry = types[id] else {
        unknown.append(id.pathDescription)
        return nil
      }
      // An invalid nested type, such as an ambiguous one, fails the spread.
      if !entry.failures.isEmpty {
        nestedFailures += entry.failures.filter { !nestedFailures.contains($0) }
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
    if !nestedFailures.isEmpty {
      return .failed(nestedFailures)
    }
    return .keys(keys, duplicates: duplicates, unknownNested: unknown)
  }

  private func isModule(_ name: String) -> Bool {
    name == module || types.keys.contains { $0.module == name }
  }

  /// A type declaration with the place it was found.
  struct Found<Syntax> {
    var id: TypeID
    var type: SyntaxTree<Syntax>.TypeDecl
    var syntax: Syntax
    var visibility: Visibility
    var site: Site
  }

  private static func collect<Syntax>(
    _ entity: SyntaxTree<Syntax>.TopLevelEntity,
    module: String,
    site: Site,
    into found: inout [Found<Syntax>]
  ) {
    switch entity.value {
    case let .declaration(.type(type)):
      collect(
        type, syntax: entity.syntax, module: module, site: site,
        enclosingVisibility: .public, defaultVisibility: .internal, into: &found
      )
    case let .extension(ext):
      guard let path = ext.extendedType.componentsWithoutGenerics() else { return }
      var nested = site
      nested.enclosing = path
      collect(
        members: ext.members, module: module, site: nested,
        enclosingVisibility: .public,
        defaultVisibility: ext.visibility == .default
          ? .internal : ext.visibility.extensionMemberVisibility(),
        into: &found
      )
    case let .ifConfig(config):
      for clause in config.clauses {
        for entity in clause.body {
          collect(entity, module: module, site: site, into: &found)
        }
      }
    case .declaration, .import:
      break
    }
  }

  private static func collect<Syntax>(
    _ type: SyntaxTree<Syntax>.TypeDecl,
    syntax: Syntax,
    module: String,
    site: Site,
    enclosingVisibility: Visibility,
    defaultVisibility: Visibility,
    into found: inout [Found<Syntax>]
  ) {
    let own = type.visibility.ifDefault(use: defaultVisibility)
    let visibility = own.lessOrEqualVisible(than: enclosingVisibility)
      ? own : enclosingVisibility
    let path = site.enclosing + [type.name]
    let isFilePrivate = visibility.lessOrEqualVisible(than: .fileprivate)
    let id = TypeID(module: module, path: path, file: isFilePrivate ? site.file : nil)
    found.append(.init(id: id, type: type, syntax: syntax, visibility: visibility, site: site))
    var nested = site
    nested.enclosing = path
    collect(
      members: type.members, module: module, site: nested,
      enclosingVisibility: visibility, defaultVisibility: .internal, into: &found
    )
  }

  private static func collect<Syntax>(
    members: SyntaxTree<Syntax>.MemberBlock,
    module: String,
    site: Site,
    enclosingVisibility: Visibility,
    defaultVisibility: Visibility,
    into found: inout [Found<Syntax>]
  ) {
    for member in members {
      switch member.value {
      case let .declaration(.type(type)):
        collect(
          type, syntax: member.syntax, module: module, site: site,
          enclosingVisibility: enclosingVisibility,
          defaultVisibility: defaultVisibility, into: &found
        )
      case let .ifConfig(ifConfig):
        collect(
          members: ifConfig.clauses.flatMap(\.body), module: module, site: site,
          enclosingVisibility: enclosingVisibility,
          defaultVisibility: defaultVisibility, into: &found
        )
      case .declaration, .initializer:
        break
      }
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

  /// Returns the nested `@Spread` fields with their types.
  private mutating func fill<Syntax>(
    _ found: Found<Syntax>,
    wrappers: Set<String>,
    diagnostics: inout Diagnostics<Syntax>
  ) -> [(type: TypeID, syntax: Syntax)] {
    var builder = EntryBuilder<Syntax>()
    builder.entry.visibility = found.visibility
    var site = found.site
    site.enclosing = found.id.path
    fill(
      members: found.type.members, clause: nil, site: site, wrappers: wrappers,
      into: &builder, diagnostics: &diagnostics
    )
    let entry = builder.entry
    // An empty `@Spreadable` stays out of the table; `diagnoseStructure`
    // reports it with the same text as the macro. A type whose only marker
    // is an unsupported `@Given` is recorded so the spread site does not
    // also call the type unknown.
    let recorded = !entry.keys.isEmpty || !entry.nested.isEmpty
      || !entry.unknownNested.isEmpty || !entry.failures.isEmpty || builder.diagnosed
    if recorded {
      types[found.id] = entry
    }
    return builder.nestedFields
  }

  /// A field under `#if` with an unresolved condition is an error, as an
  /// `@Implicit` declaration there is; its key is still read so the error
  /// does not repeat at spread sites. One key in two clauses is not also
  /// reported as a duplicate.
  private struct EntryBuilder<Syntax> {
    var entry = Entry()
    var nestedFields: [(type: TypeID, syntax: Syntax)] = []
    var diagnosed = false
    var blocks = 0
    var keyBlocks: [ImplicitKey: Int?] = [:]
    var nestedBlocks: [TypeID: Int?] = [:]

    mutating func add(_ key: ImplicitKey, block: Int?) {
      if let previous = keyBlocks[key], let previous, let block, previous != block {
        return
      }
      keyBlocks[key] = block
      entry.keys.append(key)
    }

    mutating func add(_ nested: TypeID, block: Int?) {
      if let previous = nestedBlocks[nested], let previous, let block, previous != block {
        return
      }
      nestedBlocks[nested] = block
      entry.nested.append(nested)
    }
  }

  /// Unresolved `#if` clause around a field: its number within the type and
  /// the condition it depends on.
  private typealias Clause<Syntax> = (block: Int, condition: Syntax)

  private func fill<Syntax>(
    members: SyntaxTree<Syntax>.MemberBlock,
    clause: Clause<Syntax>?,
    site: Site,
    wrappers: Set<String>,
    into builder: inout EntryBuilder<Syntax>,
    diagnostics: inout Diagnostics<Syntax>
  ) {
    for member in members {
      switch member.value {
      case let .declaration(.variable(variable)):
        fill(
          variable, clause: clause, site: site, wrappers: wrappers,
          into: &builder, diagnostics: &diagnostics
        )
      case let .ifConfig(ifConfig):
        for (condition, body) in ifConfig.clausesWithConditions(fallback: member.syntax) {
          builder.blocks += 1
          fill(
            members: body, clause: (builder.blocks, condition), site: site,
            wrappers: wrappers, into: &builder, diagnostics: &diagnostics
          )
        }
      case .declaration, .initializer:
        break
      }
    }
  }

  private func fill<Syntax>(
    _ variable: SyntaxTree<Syntax>.VariableDecl,
    clause: Clause<Syntax>?,
    site: Site,
    wrappers: Set<String>,
    into builder: inout EntryBuilder<Syntax>,
    diagnostics: inout Diagnostics<Syntax>
  ) {
    let marked = variable.attributes.contains { $0.isGiven || $0.isSpread }
    let restricted = variable.attributes.contains {
      $0.simpleIdentifier == ImplicitKeyword.SwiftAttribute.available
    }
    let block = clause?.block
    for binding in variable.bindings {
      if marked, let condition = clause?.condition {
        diagnostics.diagnose(.noMutationInIfConfig, at: binding.syntax)
        diagnostics.note(.unresolvedIfConfigCondition, at: condition)
      }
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
        builder.entry.failures.append(message)
        builder.diagnosed = true
        continue
      }
      if let given = variable.attributes.first(where: \.isGiven) {
        switch Self.givenKey(given, binding: binding) {
        case let .some(key?):
          builder.add(key, block: block)
        case .some(nil):
          break
        case nil:
          diagnostics.diagnose(Self.unsupportedGivenArgument, at: binding.syntax)
          builder.diagnosed = true
        }
      }
      if variable.attributes.contains(where: \.isSpread) {
        if let nested = binding.type?.spreadDeclarationPath(),
           case let .found(nestedID) = resolve(nested, at: site) {
          builder.add(nestedID, block: block)
          builder.nestedFields.append((nestedID, binding.syntax))
        } else if let written = binding.type {
          builder.entry.unknownNested.append(written.description)
        }
      }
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
    case let .keys(_, duplicates, unknown):
      for type in unknown {
        diagnostics.diagnose(.init(value: Self.notSpreadableMessage(type)), at: syntax)
      }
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

  /// Key of a `@Given` field: `.some(nil)` when the type is not written,
  /// nil when the argument is not supported.
  private static func givenKey<Syntax>(
    _ given: SyntaxTree<Syntax>.Attribute,
    binding: SyntaxTree<Syntax>.VariableDecl.Binding
  ) -> ImplicitKey?? {
    let arguments = given.arguments ?? []
    if arguments.isEmpty {
      return .some(binding.type.map { .type($0.description) })
    }
    if arguments.count == 1, case let .keyed(path) = arguments[0].value.value {
      return .some(.keyPath(path.joined(separator: ".")))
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
