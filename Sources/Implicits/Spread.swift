// Copyright 2026 Yandex LLC. All rights reserved.

/// Puts every `@Given` field of a `@Spreadable` value into the current scope.
///
/// On a local variable, `@Spread` works like a series of `@Implicit`
/// declarations written in its place: each given field is read once, in
/// declaration order, and written under its key. Nested `@Spread` fields of the
/// owner are spread in place, depth first.
///
/// ```swift
/// @Spreadable
/// final class PolicyGraph {
///   @Given(\.passmanEnabled) let passmanEnabled: ObservableVariable<Bool>
///   @Given let features: Features
/// }
///
/// func start(_ scope: ImplicitScope) {
///   let scope = scope.nested()
///   defer { scope.end() }
///   @Spread var policy = PolicyGraph()
///   @Spread @Implicit var graph = PolicyGraph() // also puts the graph itself
/// }
/// ```
///
/// On a member of a `@Spreadable` type, `@Spread` is a marker that re-exports
/// the givens of that field (see the `Spread()` macro).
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
/// field and one nested spread per `@Spread` field. Applies to structs,
/// classes and enums; a `@MainActor` type gets a main-actor-isolated
/// conformance.
@attached(extension, conformances: _ImplicitSpreadable, names: named(_implicitSpread))
public macro Spreadable() = #externalMacro(module: "ImplicitsMacros", type: "SpreadableMacro")

/// Marks a field of a `@Spreadable` type to be put into scope under the key of
/// its type. The field needs an explicit type annotation.
@attached(peer)
public macro Given() = #externalMacro(module: "ImplicitsMacros", type: "GivenMacro")

/// Marks a field of a `@Spreadable` type to be put into scope under `key`.
@attached(peer)
public macro Given<Key: ImplicitKeyType>(_ key: KeySpecifier<Key>) =
  #externalMacro(module: "ImplicitsMacros", type: "GivenMacro")

/// Marks a field of a `@Spreadable` type whose own givens are spread
/// together with the owner's (Scala's `export b.given`). On a local variable
/// the same name resolves to the `Spread` property wrapper.
@attached(peer)
public macro Spread() = #externalMacro(module: "ImplicitsMacros", type: "SpreadMemberMacro")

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

  @inlinable
  public func spread(_ value: some _ImplicitSpreadable) {
    value._implicitSpread(self)
  }
}

/// `@Spread @Implicit var x = value`: `Implicit` has already written `x`, then
/// its givens are spread.
extension Implicit: _ImplicitSpreadable where Key.Value: _ImplicitSpreadable {
  @inlinable
  public func _implicitSpread(_ writer: _ImplicitSpreadWriter) {
    wrappedValue._implicitSpread(writer)
  }
}
