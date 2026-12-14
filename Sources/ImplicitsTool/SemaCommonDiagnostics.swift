// Copyright 2024 Yandex LLC. All rights reserved.

extension DiagnosticMessage {
  typealias Symbol = CallableSignature
  // Symbol resolution
  static func unresolvedSymbol(_ symbol: Symbol) -> Self {
    "Unresolved symbol '\(symbol)'"
  }

  static func ambiguousUseOf(_ symbol: some CustomStringConvertible) -> Self {
    "Ambiguous use of '\(symbol)'"
  }

  static let foundCandidate: Self = "Found this candidate"

  // Unresolved #if blocks
  static let unresolvedIfConfigCondition: Self =
    "Unable to resolve condition"
  static let noMutationInIfConfig: Self =
    "Cannot mutate implicit context inside '#if' block with unresolved condition"
}

extension Diagnostics {
  /// `Ambiguous use of …` at the use, with a note at every candidate.
  mutating func diagnoseAmbiguousUse(
    of name: some CustomStringConvertible,
    at syntax: Syntax,
    candidates: some Sequence<Syntax>
  ) {
    diagnose(.ambiguousUseOf(name), at: syntax)
    for candidate in candidates {
      note(.foundCandidate, at: candidate)
    }
  }
}
