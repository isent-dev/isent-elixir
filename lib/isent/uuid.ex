defmodule Isent.UUID do
  @moduledoc false
  # UUID v7 (RFC 9562): 48-bit Unix milliseconds, version 7, variant 10, then random bits. The default
  # Idempotency-Key.

  @doc false
  @spec v7(non_neg_integer()) :: String.t()
  def v7(now_ms \\ System.system_time(:millisecond)) do
    <<rand_a::12, rand_b::62, _::6>> = :crypto.strong_rand_bytes(10)
    <<a::32, b::16, c::16, d::16, e::48>> = <<now_ms::48, 7::4, rand_a::12, 2::2, rand_b::62>>

    [<<a::32>>, <<b::16>>, <<c::16>>, <<d::16>>, <<e::48>>]
    |> Enum.map_join("-", &Base.encode16(&1, case: :lower))
  end
end
