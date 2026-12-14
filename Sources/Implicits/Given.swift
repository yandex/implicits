// Copyright 2026 Yandex LLC. All rights reserved.

/// Puts a value into the current scope, as `@Implicit var x = value` does.
///
/// ```swift
/// @Given(\.id) var id = 1
/// @Given var network = NetworkService()
/// ```
@propertyWrapper
public struct Given<Key: ImplicitKeyType> {
  public let wrappedValue: Key.Value

  @inlinable
  public init(wrappedValue: Key.Value, _: KeySpecifier<Key>) {
    Implicit<Key>.setValue(wrappedValue)
    self.wrappedValue = wrappedValue
  }

  @inlinable
  public init<T>(wrappedValue: T) where Key == TypeImplicitKey<T> {
    Implicit<Key>.setValue(wrappedValue)
    self.wrappedValue = wrappedValue
  }
}

/// Marks a field of a `@Spreadable` type to be put into scope under the key of
/// its type. The field needs an explicit type annotation. On a local variable
/// the same name resolves to the `Given` property wrapper.
@attached(peer)
public macro Given() = #externalMacro(module: "ImplicitsMacros", type: "GivenMacro")

/// Marks a field of a `@Spreadable` type to be put into scope under `key`.
@attached(peer)
public macro Given<Key: ImplicitKeyType>(_ key: KeySpecifier<Key>) =
  #externalMacro(module: "ImplicitsMacros", type: "GivenMacro")
