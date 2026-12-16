// Copyright 2023 Yandex LLC. All rights reserved.

import Testing

struct StaticAnalysisTests {
  @Test func `syntax structure`() {
    verify(file: "syntax_structure.swift")
  }

  @Test func `basic graph`() {
    verify(file: "graph_basic.swift")
  }

  @Test func `nested scopes`() {
    verify(file: "nested_scope.swift")
  }

  @Test func recursion() {
    verify(file: "graph_recursion.swift")
  }

  @Test func `object scope`() {
    verify(file: "object_scope.swift")
  }

  @Test func `symbol resolution`() {
    verify(file: "symbol_resolution.swift")
  }

  @Test func `implicit bag`() {
    verify(file: "implicit_bag.swift")
  }

  @Test func `stored implicit bag`() {
    verify(file: "stored_implicit_bag.swift")
  }

  @Test func `implicit scope order`() {
    verify(file: "implicit_scope_order.swift")
  }

  @Test func `key resolving`() {
    verify(file: "key_resolving.swift")
  }

  @Test func expressions() {
    verify(file: "expressions.swift")
  }

  @Test func `implicit map`() {
    verify(file: "implicit_map.swift")
  }

  @Test func `with scope`() {
    verify(file: "with_scope.swift")
  }

  @Test func `with named implicits`() {
    verify(file: "with_named_implicits.swift")
  }

  @Test func `with implicits macro`() {
    verify(file: "with_implicits_macro.swift")
  }

  @Test func `generated init`() {
    verify(file: "generated_init.swift")
  }

  @Test func `type resolution`() {
    verify(file: "type_resolution.swift")
  }

  @Test func `multiple file resolution`() {
    verify(files: [
      "multiple_file_resolution_f1.swift",
      "multiple_file_resolution_f2.swift",
    ])
  }

  @Test func `using implicit interface`() {
    verify(
      files: [
        "using_implicit_interface.swift",
      ],
      dependencies: [anotherModule]
    )
  }

  @Test func `using testable implicit interface`() {
    verify(
      files: [
        "using_testable_implicit_interface.swift",
      ],
      dependencies: [anotherModule]
    )
  }

  @Test func exporting() {
    verify(file: "exporting.swift", enableExporting: true)
  }

  @Test func `support file`() {
    verify(
      files: ["support_file.swift"],
      enableExporting: true,
      supportFile: "support_file_snapshot.swift",
      dependencies: [
        (modulename: "AnotherModule", files: ["another_module.swift"]),
      ]
    )
  }

  @Test func `if config filtering`() {
    verify(file: "if_config_filtering.swift", compilationConditions: ["A", "B", "C"])
  }

  @Test func `if config code block`() {
    verify(file: "if_config_code_block.swift", compilationConditions: ["A", "B", "C"])
  }

  @Test func `immediate closure`() {
    verify(file: "immediate_closure.swift")
  }

  @Test func `requirements trace`() {
    verify(file: "graph_trace.swift", traceUnresolved: true)
  }

  @Test func `local given`() {
    verify(file: "given.swift")
  }

  @Test func spread() {
    verify(file: "spread.swift")
  }

  @Test func `spread across modules`() {
    verify(
      files: ["spread_cross_module.swift"],
      dependencies: [(modulename: "SpreadOwner", files: ["spread_owner_module.swift"])]
    )
  }

  @Test func `spread type identity`() {
    verify(file: "spread_identity.swift")
  }

  @Test func `unsupported given argument`() {
    verify(file: "spread_given_argument.swift")
  }

  @Test func `spread method access level`() {
    verify(file: "spread_access.swift")
  }

  @Test func `marker order`() {
    verify(file: "spread_order.swift")
  }

  @Test func `member under a false if config is dropped`() {
    let source = """
    import Implicits

    public struct Holder {
      public func always() {}
    #if FLAG
      public func flagOnly() {}
    #endif
    }
    """
    func names(_ conditions: Set<String>) -> [String] {
      analyzeModule(
        [("holder.swift", source)], modulename: "Owner",
        compilationConditions: .enabled(conditions)
      ).publicInterface.symbols.compactMap {
        switch $0.info.kind {
        case let .memberFunction(name), let .staticFunction(name): name
        default: nil
        }
      }.sorted()
    }
    #expect(names([]) == ["always"])
    #expect(names(["FLAG"]) == ["always", "flagOnly"])
  }

  @Test func `same spread type name in two modules is ambiguous`() {
    func owner(_ value: String) -> String {
      """
      import Implicits

      public struct \(value) {}

      @Spreadable
      public struct Provider {
        @Given public var value: \(value) = \(value)()
      }
      """
    }
    let app = """
    import Implicits
    import OwnerA
    import OwnerB

    private func use(p: Provider) {
      let scope = ImplicitScope()
      defer { scope.end() }
      @Spread var provider = p
      @Implicit() var value: OwnerBValue
    }
    """
    let messages = analyzeSources(
      app, filename: "app.swift", modulename: "App",
      dependencies: [
        (modulename: "OwnerA", filename: "a.swift", source: owner("OwnerAValue")),
        (modulename: "OwnerB", filename: "b.swift", source: owner("OwnerBValue")),
      ]
    ).map(\.message)
    #expect(Set(messages) == [
      "Ambiguous use of 'Provider'", "Unresolved requirement: OwnerBValue",
    ])
  }

  @Test func `empty spreadable is rejected by the analyzer`() {
    let source = """
    import Implicits
    @Spreadable
    struct Empty {}
    """
    let messages = analyzeSources(
      source, filename: "empty.swift", modulename: "App"
    ).map(\.message)
    #expect(messages == ["'@Spreadable' type 'Empty' has no '@Given' or '@Spread' fields"])
  }
}

private let anotherModule = (modulename: "AnotherModule", files: ["another_module.swift"])
