defmodule Isent.SecretData do
  @moduledoc false
  # A response that carries a secret (a new API key's `token`, a webhook's `signing_secret`) is a struct instead of
  # a plain map, so that `inspect` (and so `IO.inspect`, Logger and crash reports) shows the secret as
  # "[redacted]". It reads like the map it replaces: `data.token`, `data[:token]`, `%{token: token} = data` and
  # `Map.get/2` give the real value, and JSON encoding (Jason, and Elixir's JSON from 1.18) writes the real values.
  #
  # Keys the SDK does not know yet go to the `extra` field, readable with `data[key]`: a struct holding keys it does
  # not declare is no longer inspected as that struct (Elixir prints it as a plain map, secret included).

  @redacted "[redacted]"

  defmacro __using__(opts) do
    fields = Keyword.fetch!(opts, :fields)
    secret = Keyword.fetch!(opts, :secret)

    quote do
      @behaviour Access

      defstruct unquote(fields) ++ [extra: %{}]

      @doc false
      def __fields__, do: unquote(fields)

      @doc false
      def __secret__, do: unquote(secret)

      @doc false
      @spec from_data(map()) :: t()
      def from_data(%{} = data) do
        {known, extra} = data |> Map.delete(:__struct__) |> Map.split(unquote(fields))
        struct!(__MODULE__, Map.put(known, :extra, extra))
      end

      @impl Access
      def fetch(data, key), do: Isent.SecretData.fetch(data, key)

      @impl Access
      def get_and_update(data, key, fun), do: Isent.SecretData.get_and_update(data, key, fun)

      @impl Access
      def pop(data, key), do: Isent.SecretData.pop(data, key)

      defimpl Inspect do
        def inspect(data, opts), do: Isent.SecretData.inspect(data, opts)
      end

      defimpl Jason.Encoder do
        def encode(data, opts), do: Jason.Encode.map(Isent.SecretData.to_map(data), opts)
      end

      if Code.ensure_loaded?(JSON.Encoder) do
        defimpl JSON.Encoder do
          def encode(data, encoder), do: JSON.Encoder.encode(Isent.SecretData.to_map(data), encoder)
        end
      end
    end
  end

  # The JSON object: the declared fields and the unknown keys, at one level as the API sent them.
  @doc false
  @spec to_map(struct()) :: map()
  def to_map(%{extra: extra} = data), do: data |> Map.from_struct() |> Map.delete(:extra) |> Map.merge(extra)

  @doc false
  @spec fetch(struct(), term()) :: {:ok, term()} | :error
  def fetch(%module{} = data, key) do
    if key in module.__fields__(), do: Map.fetch(data, key), else: Map.fetch(data.extra, key)
  end

  @doc false
  @spec get_and_update(struct(), term(), (term() -> {term(), term()} | :pop)) :: {term(), struct()}
  def get_and_update(data, key, fun) do
    current =
      case fetch(data, key) do
        {:ok, value} -> value
        :error -> nil
      end

    case fun.(current) do
      {get, value} -> {get, put(data, key, value)}
      :pop -> pop(data, key)
    end
  end

  # Popping a field the struct declares sets it to nil, so the struct stays whole.
  @doc false
  @spec pop(struct(), term()) :: {term(), struct()}
  def pop(%module{} = data, key) do
    if key in module.__fields__() do
      {Map.get(data, key), Map.put(data, key, nil)}
    else
      {value, extra} = Map.pop(data.extra, key)
      {value, %{data | extra: extra}}
    end
  end

  defp put(%module{} = data, key, value) do
    if key in module.__fields__(), do: Map.put(data, key, value), else: %{data | extra: Map.put(data.extra, key, value)}
  end

  @doc false
  @spec inspect(struct(), Inspect.Opts.t()) :: Inspect.Algebra.t()
  def inspect(%module{} = data, opts) do
    fields = module.__fields__()
    secret = module.__secret__()

    known =
      for field <- fields do
        value = Map.get(data, field)
        {field, if(field == secret and not is_nil(value), do: @redacted, else: value)}
      end

    extra = Enum.sort(data.extra)
    Inspect.Algebra.container_doc("##{Kernel.inspect(module)}<", known ++ extra, ">", opts, &pair/2, separator: ",")
  end

  defp pair({key, value}, opts) when is_atom(key),
    do: Inspect.Algebra.concat([Atom.to_string(key), ": ", Inspect.Algebra.to_doc(value, opts)])

  defp pair({key, value}, opts),
    do: Inspect.Algebra.concat([Inspect.Algebra.to_doc(key, opts), " => ", Inspect.Algebra.to_doc(value, opts)])
end
