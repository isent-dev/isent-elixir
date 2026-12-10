defmodule Isent.Response do
  @moduledoc """
  A successful response with its metadata, returned when you pass `with_response: true`:

      {:ok, %Isent.Response{data: %{id: id}} = response} =
        Isent.Emails.send(params, with_response: true)

      Isent.Response.idempotent_replayed?(response)
      #=> false
      Isent.Response.rate_limit(response)
      #=> %{limit: 10, remaining: 9, reset: 1}

  Header names are lowercased; a header sent several times is joined with `", "`.
  """

  defstruct [:data, :status, headers: %{}]

  @type t :: %__MODULE__{
          data: Isent.data() | nil,
          status: pos_integer(),
          headers: %{optional(String.t()) => String.t()}
        }

  @typedoc "The rate-limit headers as integers; `nil` when a header is absent."
  @type rate_limit :: %{
          limit: non_neg_integer() | nil,
          remaining: non_neg_integer() | nil,
          reset: non_neg_integer() | nil
        }

  @doc "A response header by (case-insensitive) name, or `nil`."
  @spec header(t(), String.t()) :: String.t() | nil
  def header(%__MODULE__{headers: headers}, name), do: Map.get(headers, String.downcase(name))

  @doc "`true` when this is the stored response of an earlier request with the same `Idempotency-Key`."
  @spec idempotent_replayed?(t()) :: boolean()
  def idempotent_replayed?(%__MODULE__{} = response), do: header(response, "idempotent-replayed") == "true"

  @doc "The `ratelimit-limit`, `ratelimit-remaining` and `ratelimit-reset` headers."
  @spec rate_limit(t()) :: rate_limit()
  def rate_limit(%__MODULE__{} = response) do
    %{
      limit: integer_header(response, "ratelimit-limit"),
      remaining: integer_header(response, "ratelimit-remaining"),
      reset: integer_header(response, "ratelimit-reset")
    }
  end

  defp integer_header(response, name) do
    with value when is_binary(value) <- header(response, name),
         {integer, ""} <- Integer.parse(String.trim(value)) do
      integer
    else
      _ -> nil
    end
  end
end
