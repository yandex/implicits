// Copyright 2026 Yandex LLC. All rights reserved.

/// Keys that a `@Spread` of each `@Spreadable` type writes, read from the
/// same markers that the `@Spreadable` macro expands: `@Given` fields of the
/// type's own body and nested `@Spread` fields. Extensions are not read,
/// the macros reject markers there.
struct SpreadTable: Sendable {
  struct Entry: Sendable {
    var keys: [ImplicitKey] = []
    var nested: [String] = []
  }

  enum FlattenResult {
    case unknownType
    case cycle([String])
    case keys([ImplicitKey], duplicates: [ImplicitKey])
  }

  var types: [String: Entry] = [:]

  static func build(_ files: [[SyntaxTree<some Any>.TopLevelEntity]]) -> SpreadTable {
    var table = SpreadTable()
    for file in files {
      for entity in file {
        if case let .declaration(.type(type)) = entity.value {
          table.add(type)
        }
      }
    }
    return table
  }

  /// Adds already flattened entries of dependencies; local types win.
  mutating func merge(_ spreadables: [ImplicitModuleInterface.Spreadable]) {
    for spreadable in spreadables where types[spreadable.type] == nil {
      types[spreadable.type] = Entry(keys: spreadable.keys)
    }
  }

  /// Flattened keys of `localTypes` for the module interface; types whose
  /// spread is invalid are left out, the spread site reports them.
  func exported(_ localTypes: some Sequence<String>) -> [ImplicitModuleInterface.Spreadable] {
    localTypes.sorted().compactMap { type in
      guard case let .keys(keys, duplicates) = flatten(type), duplicates.isEmpty else {
        return nil
      }
      return .init(type: type, keys: keys)
    }
  }

  func flatten(_ type: String) -> FlattenResult {
    var keys: [ImplicitKey] = []
    var seen = Set<ImplicitKey>()
    var duplicates: [ImplicitKey] = []
    var stack: [String] = []
    func visit(_ type: String) -> FlattenResult? {
      if let index = stack.firstIndex(of: type) {
        return .cycle(Array(stack[index...]) + [type])
      }
      guard let entry = types[type] else { return .unknownType }
      stack.append(type)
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
    if let failure = visit(type) {
      return failure
    }
    return .keys(keys, duplicates: duplicates)
  }

  private mutating func add(_ type: SyntaxTree<some Any>.TypeDecl) {
    for member in type.members {
      guard case let .declaration(declaration) = member.value else { continue }
      switch declaration {
      case let .type(nestedType):
        add(nestedType)
      case let .variable(variable) where type.attributes.contains(where: \.isSpreadable):
        for binding in variable.bindings {
          if let given = variable.attributes.first(where: \.isGiven) {
            let key: ImplicitKey? =
              switch given.arguments?.first?.value.value {
              case let .keyed(path)?: .keyPath(path.joined(separator: "."))
              default: binding.type.map { .type($0.description) }
              }
            if let key {
              types[type.name, default: Entry()].keys.append(key)
            }
          }
          if variable.attributes.contains(where: \.isSpread), let nested = binding.type {
            types[type.name, default: Entry()].nested.append(nested.description)
          }
        }
      default:
        continue
      }
    }
  }
}
