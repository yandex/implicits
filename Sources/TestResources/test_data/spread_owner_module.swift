import Implicits

// Owner module for the cross-module spread test (see spread_cross_module.swift).

public struct CrossA {}
public struct CrossB {}

extension ImplicitsKeys {
  // expected-key public crossFlag: Bool
  public static let crossFlag = Key<Bool>()
}

@Spreadable
public struct CrossNested {
  @Given public var b: CrossB = CrossB()
}

@Spreadable
public final class CrossOwnerGraph {
  @Given public var a: CrossA = CrossA()
  @Given(\.crossFlag) public var flag: Bool = true
  @Spread public var nested: CrossNested = CrossNested()
  public init() {}
}
