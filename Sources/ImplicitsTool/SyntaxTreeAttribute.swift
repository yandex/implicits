// Copyright 2023 Yandex LLC. All rights reserved.

private enum MarkerForm {
  case unqualified, qualified, none
}

extension SyntaxTree.Attribute {
  var simpleIdentifier: String? {
    name.simpleIdentifier
  }

  var isImplicit: Bool {
    simpleIdentifier == ImplicitKeyword.Annotation.implicit
  }

  var isSpreadable: Bool {
    markerForm(ImplicitKeyword.Annotation.spreadable) != .none
  }

  var isGiven: Bool {
    markerForm(ImplicitKeyword.Annotation.given) != .none
  }

  var isSpread: Bool {
    markerForm(ImplicitKeyword.Annotation.spread) != .none
  }

  /// A property wrapper other than `@Given`, `@Spread` and `@Spreadable`.
  /// `@Implicit` always counts: it lives in the library, not in this module.
  /// Other wrappers count only when this module declares them, so an ordinary
  /// attribute such as `@MainActor` or `@available` is not one.
  func isForeignPropertyWrapper(_ declaredWrappers: Set<String>) -> Bool {
    if isGiven || isSpread || isSpreadable { return false }
    if isImplicit { return true }
    guard let name = simpleIdentifier else { return false }
    return declaredWrappers.contains(name)
  }

  /// Unqualified `@Spread` is the user's property wrapper when the module
  /// declares one. `@Implicits.Spread` is always the marker.
  func isSpreadMarker(shadowedByWrapper: Bool) -> Bool {
    switch markerForm(ImplicitKeyword.Annotation.spread) {
    case .qualified: true
    case .unqualified: !shadowedByWrapper
    case .none: false
    }
  }

  private func markerForm(_ marker: String) -> MarkerForm {
    switch name {
    case .identifier(marker):
      .unqualified
    case let .member(parts):
      parts.compactMap(\.simpleIdentifier) == [ImplicitKeyword.importModuleName, marker]
        ? .qualified
        : .none
    default:
      .none
    }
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
