// Copyright 2024 Yandex LLC. All rights reserved.

/// The `Automaton` represents a finite state machine used to match sequences of elements.
///
/// Unlike a typical finite state machine (FSM), this automaton supports multiple patterns and acts
/// similarly
/// to a trie. Each pattern has an associated value, and matching a sequence returns a list of all
/// values
/// associated with the patterns that match, rather than just a boolean result.
///
/// **Example Usage:**
/// ```swift
/// var automaton = Automaton<String, Int>()
///
/// // Add a pattern: exact sequence "a", "b", "c" with value 1
/// automaton.addPattern(
///   .sequence([
///     .exact("a"),
///     .exact("b"),
///     .exact("c")
///   ]),
///   value: 1
/// )
///
/// // Add a pattern: "a", optional "b", "c" with value 2
/// automaton.addPattern(
///   .sequence([
///     .exact("a"),
///     .optional(.exact("b")),
///     .exact("c")
///   ]),
///   value: 2
/// )
///
/// // Matching sequences
/// automaton.match(["a", "b", "c"]) // Returns [1, 2]
/// automaton.match(["a", "c"])      // Returns [2]
/// ```
public struct Automaton<T: Hashable, Value> {
  /// A pattern is a sequence of transitions that should be matched in order.
  public enum Pattern {
    /// Matches a sequence of transitions.
    case sequence([Pattern])
    /// Matches a single transition, which may or may not be present.
    indirect case optional(Pattern)
    /// Matches a sequence of transitions, which may or may not be present.
    indirect case zeroOrMore(Pattern)
    /// Matches a single transition, which matched exactly.
    case exact(T)
  }

  private struct State {
    var transitions = [T: Int]()
    var values = [Value]()
    /// The state this one was copied from. Its values match here too, so `match` follows this
    /// link; states without values are skipped.
    var inherited: Int?
    /// How many transitions and `inherited` links lead to this state.
    var references = 0
  }

  /// Key of a state created while adding a pattern: the state it copies and where the new
  /// pattern is. `base` is nil when there is nothing to copy.
  fileprivate struct Layer: Hashable {
    var base: Int?
    var positions: BitSet
  }

  /// A pattern as numbered positions, one per `exact`. For `ab?c` a is 0, b is 1, c is 2 and
  /// `following` has the edges 0 to 1, 0 to 2 and 1 to 2.
  fileprivate struct Positions {
    /// The positions a part of the pattern can start and end with.
    struct Part {
      var first: BitSet
      var last: BitSet
      var isSkippable: Bool
    }

    var symbols = [T]()
    /// An edge leads from a position to each position that can come right after it.
    var following = AdjacencyMatrix()
  }

  /// Working memory of adding a pattern. `addPatterns` allocates it once for all its patterns.
  fileprivate struct Scratch {
    private var positions = Positions()
    /// The states created for the pattern that is being added.
    private var layers = [Layer: Int]()
    /// The created states the pattern is not continued from yet. Empty between patterns: a
    /// pattern is added when `takePending` has nothing left.
    private var pending = [(state: Int, positions: BitSet)]()
    /// The positions of each symbol among those reachable from one state. Empty between
    /// states: `takeGroup` takes out every group that `group` makes.
    private var bySymbol = [T: BitSet]()
  }

  private var states = [State()]

  /// The number of states, the start state included.
  public var stateCount: Int {
    states.count
  }

  public init() {}

  /// Adds a new pattern to the automaton with the specified value. To add many patterns use
  /// `addPatterns`, which is more efficient.
  public mutating func addPattern(_ pattern: Pattern, value: Value) {
    var scratch = Scratch()
    addPattern(pattern, value: value, scratch: &scratch)
  }

  /// Adds new patterns to the automaton, each with its value. This is more efficient than
  /// adding them one by one: the working memory is allocated once for all of them.
  public mutating func addPatterns(_ patterns: some Sequence<(Pattern, Value)>) {
    var scratch = Scratch()
    for (pattern, value) in patterns {
      addPattern(pattern, value: value, scratch: &scratch)
    }
  }

  private mutating func addPattern(_ pattern: Pattern, value: Value, scratch: inout Scratch) {
    let whole = scratch.start(pattern)
    if whole.isSkippable {
      states[0].values.append(value)
    }
    func advance(from state: Int, to reachable: some Collection<Int>) {
      scratch.group(reachable)
      for position in reachable {
        // Positions with one symbol are handled together, at the first of them.
        guard let (symbol, next) = scratch.takeGroup(at: position) else { continue }
        let base = states[state].transitions[symbol]
        let layer = Layer(base: base, positions: next)
        let target: Int
        if let created = scratch[created: layer] {
          target = created
        } else {
          let values = next.isDisjoint(with: whole.last) ? [] : [value]
          if let base, states[base].references == 1 {
            // Only this transition leads to `base`, so no other input ends up there and it
            // takes the pattern without a copy.
            states[base].values += values
            target = base
          } else {
            // `base` stays as it is: other inputs may lead to it without matching this pattern.
            target = addCopy(of: base, values: values)
            scratch[created: layer] = target
          }
          scratch.addPending(state: target, positions: next)
        }
        if target != base {
          if let base {
            states[base].references -= 1
          }
          states[target].references += 1
          states[state].transitions[symbol] = target
        }
      }
    }
    advance(from: 0, to: whole.first)
    while let (state, reachable) = scratch.takePending() {
      advance(from: state, to: reachable)
    }
  }

  /// Matches the specified sequence and returns a list of values associated with the matching
  /// patterns
  public func match(_ input: some Sequence<T>) -> [Value] {
    var state = 0
    for symbol in input {
      guard let next = states[state].transitions[symbol] else { return [] }
      state = next
    }
    var values = [Value]()
    var matched: Int? = state
    while let index = matched {
      values += states[index].values
      matched = states[index].inherited
    }
    return values
  }

  private mutating func addCopy(of base: Int?, values: [Value]) -> Int {
    var copy = State(values: values)
    if let base {
      copy.transitions = states[base].transitions
      copy.inherited = states[base].values.isEmpty ? states[base].inherited : base
    }
    for target in copy.transitions.values {
      states[target].references += 1
    }
    if let inherited = copy.inherited {
      states[inherited].references += 1
    }
    states.append(copy)
    return states.count - 1
  }
}

extension Automaton.Positions {
  /// Replaces the positions with those of `pattern`. Returns the part that is all of it.
  mutating func number(_ pattern: Automaton.Pattern) -> Part {
    symbols.removeAll(keepingCapacity: true)
    following.removeEdges(resizingTo: pattern.symbolCount)
    return add(pattern)
  }

  private mutating func add(_ pattern: Automaton.Pattern) -> Part {
    switch pattern {
    case let .exact(symbol):
      let position = BitSet(symbols.count)
      symbols.append(symbol)
      return Part(first: position, last: position, isSkippable: false)
    case let .optional(subPattern):
      var part = add(subPattern)
      part.isSkippable = true
      return part
    case let .zeroOrMore(subPattern):
      var part = add(subPattern)
      following.connect(part.last, to: part.first)
      part.isSkippable = true
      return part
    case let .sequence(subPatterns):
      var whole = Part(first: BitSet(), last: BitSet(), isSkippable: true)
      for subPattern in subPatterns {
        let part = add(subPattern)
        following.connect(whole.last, to: part.first)
        if whole.isSkippable {
          whole.first.formUnion(part.first)
        }
        if part.isSkippable {
          whole.last.formUnion(part.last)
        } else {
          whole.last = part.last
        }
        whole.isSkippable = whole.isSkippable && part.isSkippable
      }
      return whole
    }
  }
}

extension Automaton.Scratch {
  /// Makes the memory ready for `pattern`, keeping what is allocated. Returns the part of the
  /// pattern that is all of it.
  mutating func start(_ pattern: Automaton.Pattern) -> Automaton.Positions.Part {
    layers.removeAll(keepingCapacity: true)
    return positions.number(pattern)
  }

  /// The state created for `layer`, nil when there is none.
  subscript(created layer: Automaton.Layer) -> Int? {
    get { layers[layer] }
    set { layers[layer] = newValue }
  }

  /// Puts `reachable` into groups by symbol.
  mutating func group(_ reachable: some Collection<Int>) {
    for position in reachable {
      bySymbol[positions.symbols[position], default: BitSet()].insert(position)
    }
  }

  /// The symbol at `position` with its group, nil when the group is already taken.
  mutating func takeGroup(at position: Int) -> (symbol: T, positions: BitSet)? {
    let symbol = positions.symbols[position]
    guard let group = bySymbol.removeValue(forKey: symbol) else { return nil }
    return (symbol, group)
  }

  /// Leaves `state`, which the pattern reaches at `positions`, to be continued from later.
  mutating func addPending(state: Int, positions: BitSet) {
    pending.append((state: state, positions: positions))
  }

  /// A state to continue from and the positions that can come next there, nil when no state
  /// is left.
  mutating func takePending() -> (state: Int, reachable: AdjacencyMatrix.Successors)? {
    guard let (state, current) = pending.popLast() else { return nil }
    return (state, positions.following.successors(of: current))
  }
}

extension Automaton.Pattern {
  fileprivate var symbolCount: Int {
    switch self {
    case .exact: 1
    case let .optional(subPattern), let .zeroOrMore(subPattern): subPattern.symbolCount
    case let .sequence(subPatterns): subPatterns.reduce(0) { $0 + $1.symbolCount }
    }
  }
}

extension Automaton.Pattern: ExpressibleByArrayLiteral {
  public init(arrayLiteral elements: Self...) {
    self = .sequence(elements)
  }

  @_disfavoredOverload
  public static func optional(_ transition: T) -> Automaton.Pattern {
    .optional(.exact(transition))
  }
}

/// A directed graph on `size` numbered nodes.
private struct AdjacencyMatrix {
  /// The nodes that edges lead to from the given nodes. A node comes up once for each edge
  /// that leads to it.
  struct Successors: Collection {
    /// The place of an edge: its source in `sources` and its bit in the matrix.
    struct Index: Comparable {
      fileprivate var source: BitSet.Index
      fileprivate var edge: BitSet.Index

      static func <(lhs: Self, rhs: Self) -> Bool {
        lhs.edge < rhs.edge
      }
    }

    private var matrix: AdjacencyMatrix
    private var sources: BitSet

    var startIndex: Index {
      firstEdge(fromSourceAt: sources.startIndex)
    }

    var endIndex: Index {
      Index(source: sources.endIndex, edge: matrix.edges.endIndex)
    }

    init(of sources: BitSet, in matrix: AdjacencyMatrix) {
      self.matrix = matrix
      self.sources = sources
    }

    subscript(position: Index) -> Int {
      matrix.edges[position.edge] - matrix.row(of: sources[position.source]).lowerBound
    }

    func index(after position: Index) -> Index {
      let row = matrix.row(of: sources[position.source])
      if let edge = matrix.edges.index(after: position.edge, before: row.upperBound) {
        return Index(source: position.source, edge: edge)
      }
      return firstEdge(fromSourceAt: sources.index(after: position.source))
    }

    /// The first edge from the source at `source` or from a later source.
    private func firstEdge(fromSourceAt source: BitSet.Index) -> Index {
      var source = source
      while source != sources.endIndex {
        if let edge = matrix.edges.firstIndex(in: matrix.row(of: sources[source])) {
          return Index(source: source, edge: edge)
        }
        source = sources.index(after: source)
      }
      return endIndex
    }
  }

  private var size = 0
  /// Bit `source * size + target` is set when an edge leads from `source` to `target`.
  private var edges = BitSet()

  /// Removes the edges and makes the graph one on `size` nodes.
  mutating func removeEdges(resizingTo size: Int) {
    self.size = size
    edges.removeAll(keepingCapacity: true)
  }

  /// Adds an edge from each of `sources` to each of `targets`.
  mutating func connect(_ sources: BitSet, to targets: BitSet) {
    for source in sources {
      let row = row(of: source)
      for target in targets {
        edges.insert(row.lowerBound + target)
      }
    }
  }

  func successors(of sources: BitSet) -> Successors {
    Successors(of: sources, in: self)
  }

  /// The bits of `edges` for the edges from `source`, in the order of their targets.
  private func row(of source: Int) -> Range<Int> {
    source * size..<(source + 1) * size
  }
}

/// A set of small non-negative integers, one bit for each. Can be replaced with `BitSet` from
/// swift-collections if we decide to depend on that package.
private struct BitSet: Hashable, Collection {
  /// The place of a member.
  struct Index: Comparable {
    /// The element of `words` the member is in.
    fileprivate var word: Int
    /// The bit of that element the member is.
    fileprivate var bit: Int

    static func <(lhs: Self, rhs: Self) -> Bool {
      (lhs.word, lhs.bit) < (rhs.word, rhs.bit)
    }
  }

  /// 64 members per element, with no zero at the end.
  private var words = [UInt64]()

  var startIndex: Index {
    firstIndex(in: 0..<words.count * 64) ?? endIndex
  }

  var endIndex: Index {
    Index(word: words.count, bit: 0)
  }

  init() {}

  init(_ member: Int) {
    insert(member)
  }

  subscript(position: Index) -> Int {
    position.word * 64 + position.bit
  }

  func index(after position: Index) -> Index {
    index(after: position, before: words.count * 64) ?? endIndex
  }

  /// The place of the next member after the one at `position`, if it is less than `end`.
  func index(after position: Index, before end: Int) -> Index? {
    firstIndex(word: position.word, from: position.bit + 1, before: end)
  }

  /// The place of the smallest member that is in `bounds`.
  func firstIndex(in bounds: Range<Int>) -> Index? {
    firstIndex(
      word: bounds.lowerBound / 64,
      from: bounds.lowerBound % 64,
      before: bounds.upperBound
    )
  }

  /// The place of the first member from `bit` of the element at `word` on, if it is less
  /// than `end`.
  private func firstIndex(word: Int, from bit: Int, before end: Int) -> Index? {
    var word = word
    guard word < words.count else { return nil }
    var rest = words[word] & (UInt64.max << bit)
    while rest == 0 {
      word += 1
      guard word < words.count, word * 64 < end else { return nil }
      rest = words[word]
    }
    let index = Index(word: word, bit: rest.trailingZeroBitCount)
    return self[index] < end ? index : nil
  }

  mutating func removeAll(keepingCapacity keepCapacity: Bool) {
    words.removeAll(keepingCapacity: keepCapacity)
  }

  mutating func insert(_ member: Int) {
    while words.count <= member / 64 {
      words.append(0)
    }
    words[member / 64] |= 1 << (member % 64)
  }

  mutating func formUnion(_ other: Self) {
    for (index, word) in other.words.enumerated() {
      if index < words.count {
        words[index] |= word
      } else {
        words.append(word)
      }
    }
  }

  func isDisjoint(with other: Self) -> Bool {
    zip(words, other.words).allSatisfy { $0 & $1 == 0 }
  }
}
