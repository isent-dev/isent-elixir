defmodule Isent.UUIDTest do
  use ExUnit.Case, async: true

  doctest Isent.Error

  test "v7 has the version, variant and timestamp" do
    uuid = Isent.UUID.v7(0x0190_1234_5678)
    assert uuid =~ ~r/^01901234-5678-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/
  end

  test "v7 sorts by time and is unique" do
    uuids = for ms <- 1..200, do: Isent.UUID.v7(1_700_000_000_000 + ms)
    assert uuids == Enum.sort(uuids)
    assert length(Enum.uniq(uuids)) == 200
  end
end
