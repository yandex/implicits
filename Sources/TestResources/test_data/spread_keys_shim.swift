import Implicits

// Compile-only shim: in a real build the support file generates this accessor
// from `static let crossFlag = Key<Bool>()`. Not analyzed by any test.
extension ImplicitsKeys {
  public enum _CrossFlagTag {}
  public var crossFlag: ImplicitKey<Bool, _CrossFlagTag>.Type {
    ImplicitKey<Bool, _CrossFlagTag>.self
  }
}
