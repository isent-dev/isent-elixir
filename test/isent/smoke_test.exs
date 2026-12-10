prev_smoke_load_only = System.get_env("ISENT_SMOKE_LOAD_ONLY")
System.put_env("ISENT_SMOKE_LOAD_ONLY", "1")

try do
  unless Code.ensure_loaded?(Isent.Smoke) do
    Code.require_file("examples/smoke.exs", Path.expand("../..", __DIR__))
  end
after
  if prev_smoke_load_only do
    System.put_env("ISENT_SMOKE_LOAD_ONLY", prev_smoke_load_only)
  else
    System.delete_env("ISENT_SMOKE_LOAD_ONLY")
  end
end

defmodule Isent.SmokeTest do
  use ExUnit.Case, async: true

  test "single-mailbox recipient parser matches shared RFC 5322 conformance vectors" do
    vectors_path = Path.expand("../../tests/contract/smoke-mailbox-vectors.json", __DIR__)
    vectors = vectors_path |> File.read!() |> Jason.decode!()
    assert length(vectors) >= 25

    for %{"input" => input, "expected" => expected} <- vectors do
      assert Isent.Smoke.extract_mailbox(input) == expected, "input: #{inspect(input)}"
    end

    list_vectors_path = Path.expand("../../tests/contract/smoke-recipient-list-vectors.json", __DIR__)
    list_vectors = list_vectors_path |> File.read!() |> Jason.decode!()
    assert length(list_vectors) >= 10

    for %{"recipients" => recipients, "to" => to, "expected" => expected} = entry <- list_vectors do
      assert Isent.Smoke.has_expected_recipient?(recipients, to) == expected, "entry: #{inspect(entry)}"
    end

    refute Isent.Smoke.has_expected_recipient?(["smoke@example.com", 123], "smoke@example.com")
    refute Isent.Smoke.has_expected_recipient?([123, "smoke@example.com"], "smoke@example.com")
    refute Isent.Smoke.has_expected_recipient?([nil, "smoke@example.com"], "smoke@example.com")
    refute Isent.Smoke.has_expected_recipient?(["smoke@example.com", nil], "smoke@example.com")
    refute Isent.Smoke.has_expected_recipient?("smoke@example.com", "smoke@example.com")
  end
end
