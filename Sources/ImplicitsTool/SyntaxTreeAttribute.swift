// Copyright 2023 Yandex LLC. All rights reserved.

extension SyntaxTree.Attribute {
  var simpleIdentifier: String? {
    name.simpleIdentifier
  }

  var isImplicit: Bool {
    simpleIdentifier == ImplicitKeyword.Annotation.implicit
  }

  var isGiven: Bool {
    simpleIdentifier == ImplicitKeyword.Annotation.given
  }

  var isSpreadable: Bool {
    simpleIdentifier == ImplicitKeyword.Annotation.spreadable
  }

  var isSpread: Bool {
    simpleIdentifier == ImplicitKeyword.Annotation.spread
  }

  var isImplicitSpi: Bool {
    guard
      simpleIdentifier == ImplicitKeyword.SwiftAttribute.spi,
      let args = arguments,
      let arg = args.first, args.count == 1
    else {
      return false
    }
    return arg.value.value.simpleIdentifier() == ImplicitKeyword.SPI.annotationName
  }

  var isTestable: Bool {
    self.simpleIdentifier == ImplicitKeyword.SwiftAttribute.testable && self.arguments == nil
  }

  var isExported: Bool {
    self.simpleIdentifier == ImplicitKeyword.SwiftAttribute.exported && self.arguments == nil
  }

  var importAttribute: SupportFile.ImportAttribute? {
    switch (name, arguments) {
    case (.identifier(ImplicitKeyword.SwiftAttribute.testable), nil): .testable
    case (.identifier(ImplicitKeyword.SwiftAttribute.exported), nil): .exported
    case let (.identifier(ImplicitKeyword.SwiftAttribute.spi), args?) where args.count == 1:
      args.first?.value.value.simpleIdentifier().map(SupportFile.ImportAttribute.spi)
    default: nil
    }
  }
}

extension SyntaxTree.ImportDecl {
  /// `@testable import`: the module's testable symbols and spreadables are
  /// visible in this file.
  var isTestable: Bool {
    attributes.contains(where: \.isTestable)
  }
}

extension Array {
  /// The first attribute that `isMarker` accepts has a property wrapper above
  /// it: one of `wrapperNames`, see `SyntaxTree.propertyWrapperNames(in:)`.
  func isMarker<Syntax>(
    _ isMarker: (SyntaxTree<Syntax>.Attribute) -> Bool,
    precededByWrapperIn wrapperNames: Set<String>
  ) -> Bool where Element == SyntaxTree<Syntax>.Attribute {
    guard let index = firstIndex(where: isMarker) else { return false }
    return self[..<index].contains { $0.simpleIdentifier.map(wrapperNames.contains) ?? false }
  }
}

extension SyntaxTree {
  /// `Implicit` and the `@propertyWrapper` types declared in `files`.
  static func propertyWrapperNames(in files: [[TopLevelEntity]]) -> Set<String> {
    var names: Set<String> = [ImplicitKeyword.Annotation.implicit]
    func collect(_ type: TypeDecl) {
      if type.attributes.contains(where: {
        $0.simpleIdentifier == ImplicitKeyword.SwiftAttribute.propertyWrapper
      }) {
        names.insert(type.name)
      }
      for member in type.members {
        if case let .declaration(.type(nested)) = member.value { collect(nested) }
      }
    }
    for entity in files.joined() {
      if case let .declaration(.type(type)) = entity.value { collect(type) }
    }
    return names
  }
}
