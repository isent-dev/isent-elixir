defmodule Isent.Client do
  @moduledoc """
  The client configuration: API key, base URL, timeout, retries and extra `Req` options.

  Build one with `Isent.client/1` (or `new/1`) and pass it as the first argument of any API function, or leave
  it out to use the default client, built from your configuration on every call:

      # config/runtime.exs
      config :isent, api_key: System.fetch_env!("ISENT_API_KEY")

  Each option is read from, in order: the keyword list you pass, the `:isent` application environment, then
  (for `:api_key` and `:base_url`) the `ISENT_API_KEY` and `ISENT_BASE_URL` environment variables.

  A client without an API key can be built; its requests return `{:error, %Isent.Error{name: :missing_api_key}}`
  without calling the API.
  """

  @default_base_url "https://api.isent.dev/v1"

  @enforce_keys [:api_key, :base_url]
  defstruct api_key: nil,
            base_url: @default_base_url,
            receive_timeout: 30_000,
            max_retries: 2,
            req_options: [],
            headers: [],
            sleep: &Process.sleep/1

  @typedoc """
  A client. `:sleep` is the function used to wait between retries; replace it only in tests.
  """
  @type t :: %__MODULE__{
          api_key: String.t() | nil,
          base_url: String.t(),
          receive_timeout: non_neg_integer(),
          max_retries: non_neg_integer(),
          req_options: keyword(),
          headers: [{String.t(), String.t()}],
          sleep: (non_neg_integer() -> any())
        }

  @typedoc """
  Options for `new/1`:

    * `:api_key` - an `is_live_` or `is_test_` key. Default: `config :isent, :api_key`, then `ISENT_API_KEY`.
    * `:base_url` - default `#{@default_base_url}`, or `config :isent, :base_url`, or `ISENT_BASE_URL`.
    * `:receive_timeout` - milliseconds per attempt. Default 30 000.
    * `:max_retries` - retries after the first attempt, for safe requests only (GETs and sends with an
      idempotency key). Default 2.
    * `:req_options` - extra options for `Req.new/1` (a `:plug` for tests, `:connect_options`, `:finch` ...).
    * `:headers` - headers sent with every request.
  """
  @type options :: [
          api_key: String.t() | nil,
          base_url: String.t(),
          receive_timeout: non_neg_integer(),
          max_retries: non_neg_integer(),
          req_options: keyword(),
          headers: [{String.t(), String.t()}] | %{optional(String.t()) => String.t()},
          sleep: (non_neg_integer() -> any())
        ]

  @doc """
  Builds a client from `options`, falling back to the application environment and environment variables.
  """
  @spec new(options()) :: t()
  def new(options \\ []) when is_list(options) do
    %__MODULE__{
      api_key: option(options, :api_key, "ISENT_API_KEY", nil),
      base_url: options |> option(:base_url, "ISENT_BASE_URL", @default_base_url) |> String.trim_trailing("/"),
      receive_timeout: option(options, :receive_timeout, nil, 30_000),
      max_retries: option(options, :max_retries, nil, 2),
      req_options: option(options, :req_options, nil, []),
      headers: options |> option(:headers, nil, []) |> Enum.map(fn {k, v} -> {String.downcase(to_string(k)), v} end),
      sleep: Keyword.get(options, :sleep, &Process.sleep/1)
    }
  end

  @doc "The default client: `new/1` with no options, so configuration and environment only."
  @spec default() :: t()
  def default, do: new([])

  @doc "The default base URL, `#{@default_base_url}`."
  @spec default_base_url() :: String.t()
  def default_base_url, do: @default_base_url

  defp option(options, key, env_var, default) do
    case Keyword.fetch(options, key) do
      {:ok, value} when not is_nil(value) ->
        value

      _ ->
        case Application.get_env(:isent, key) do
          nil -> env(env_var) || default
          value -> value
        end
    end
  end

  defp env(nil), do: nil

  defp env(name) do
    case System.get_env(name) do
      nil -> nil
      "" -> nil
      value -> value
    end
  end

  defimpl Inspect do
    import Inspect.Algebra

    @spec inspect(Isent.Client.t(), Inspect.Opts.t()) :: Inspect.Algebra.t()
    def inspect(client, opts) do
      key = if client.api_key, do: "[redacted]"

      concat([
        "#Isent.Client<",
        to_doc([api_key: key, base_url: client.base_url, max_retries: client.max_retries], opts),
        ">"
      ])
    end
  end
end
