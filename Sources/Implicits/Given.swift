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
