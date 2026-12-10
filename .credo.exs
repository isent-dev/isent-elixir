%{
  configs: [
    %{
      name: "default",
      files: %{included: ["lib/", "test/", "config/", "examples/", "mix.exs"], excluded: [~r"/_build/", ~r"/deps/"]},
      strict: true,
      color: true,
      checks: %{
        extra: [
          {Credo.Check.Readability.MaxLineLength, [max_length: 120]},
          {Credo.Check.Readability.Specs, [files: %{included: ["lib/"]}]}
        ]
      }
    }
  ]
}
