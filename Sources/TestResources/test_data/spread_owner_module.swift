import Implicits

// Owner module for the cross-module spread test (see spread_cross_module.swift).

public struct CrossA {}
public struct CrossB {}

extension ImplicitsKeys {
  // expected-key public crossFlag: Bool
  public static let crossFlag = Key<Bool>()
}

@Spreadable
public final class CrossOwnerProvider {
  @Given public var a: CrossA = CrossA()
  @Given public var b: CrossB = CrossB()
  @Given(\.crossFlag) public var flag: Bool = true
  public init() {}
}
