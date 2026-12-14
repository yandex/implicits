// Copyright 2026 Yandex LLC. All rights reserved.

/// Puts every `@Given` field of a `@Spreadable` value into the current scope.
///
/// `@Spread var x = provider` works like the `@Implicit` declarations written
/// in its place: each given field is read once, in declaration order, and
/// written under its key.
///
/// ```swift
/// @Spreadable
/// final class PolicyProvider {
///   @Given(\.passmanEnabled) let passmanEnabled: ObservableVariable<Bool>
///   @Given let features: Features
/// }
///
/// func start(_ scope: ImplicitScope) {
///   let scope = scope.nested()
///   defer { scope.end() }
///   @Spread var policy = PolicyProvider()
/// }
/// ```
@propertyWrapper
public struct Spread<Value: _ImplicitSpreadable> {
  public let wrappedValue: Value

  @inlinable
  public init(wrappedValue: Value) {
    wrappedValue._implicitSpread(_ImplicitSpreadWriter())
    self.wrappedValue = wrappedValue
  }
}

/// Generates the conformance that `@Spread` uses: one write per `@Given`
/// field. Applies to structs, classes and enums; a `@MainActor` type gets a
/// main-actor-isolated conformance.
@attached(extension, conformances: _ImplicitSpreadable, names: named(_implicitSpread))
public macro Spreadable() = #externalMacro(module: "ImplicitsMacros", type: "SpreadableMacro")

/// Implementation detail of `@Spreadable`; do not conform manually.
/// Public because the conformance is generated in the owner's module and used
/// by `@Spread` in other modules.
public protocol _ImplicitSpreadable {
  func _implicitSpread(_ writer: _ImplicitSpreadWriter)
}

/// Writes spread values into the current scope. Obtains the store once per
/// spread instead of once per key.
public struct _ImplicitSpreadWriter {
  @usableFromInline
  internal var store: TypedStore

  @inlinable
  internal init() {
    store = .current()
  }

  @inlinable
  public func give<Key: ImplicitKeyType>(
    _ value: Key.Value, _: KeySpecifier<Key>
  ) {
    store[Key.self] = value
  }

  @inlinable
  public func give<T>(_ value: T) {
    store[T.self] = value
  }
}
