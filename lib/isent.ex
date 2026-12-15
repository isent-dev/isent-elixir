defmodule Isent do
  @moduledoc """
  The official Elixir SDK for the [isent](https://isent.dev) email API.

      {:ok, %{id: id}} =
        Isent.Emails.send(%{
          from: "Acme <hello@mail.acme.com>",
          to: "amira@example.com",
          subject: "Welcome to Acme",
          html: "<p>Welcome!</p>"
        })

  Every operation of the API has a function in a resource module (`Isent.Emails`, `Isent.ReceivedEmails`,
  `Isent.ReceivedEmails.Attachments`, `Isent.Domains`,
  `Isent.ApiKeys`, `Isent.Contacts`, `Isent.Segments`, `Isent.Topics`, `Isent.Broadcasts`, `Isent.Templates`,
  `Isent.Events`, `Isent.Webhooks` and `Isent.Suppressions`). Each function:

    * takes an optional `Isent.Client` as its first argument; without one it builds the default client from
      your configuration (see `Isent.Client.new/1`);
    * returns `{:ok, data}` or `{:error, %Isent.Error{}}`, and has a bang variant (`send!/1`) that returns the
      data or raises the `Isent.Error`;
    * takes per-request options as its last argument (see `t:opts/0`).

  ## Response data

  Attachment downloads return a binary. JSON responses are maps.
  Every key the API documents is an atom with exactly the API's name (`:id`, `:created_at`,
  `:has_more`); keys the API adds later arrive as strings until the SDK knows them. Your own data is never
  turned into atoms: contact `properties`, email `headers`, template `variables`, segment `filter`, event and
  delivery `payload`, and delivery and sandbox event `data` stay string-keyed maps. Timestamps are ISO
  8601 strings.
  """

  @version Mix.Project.config()[:version]

  @typedoc "Request parameters: a map or a keyword list, with the API's snake_case names as keys."
  @type params :: map() | keyword()

  @typedoc """
  Per-request options, the last argument of every function.

    * `:idempotency_key` - the `Idempotency-Key` for `Isent.Emails.send/2`, `Isent.Emails.batch/2` and
      `Isent.Events.send/2`. A UUID v7 is generated for you; pass your own to make a retry from your side (a
      later process, a job queue) return the first response instead of sending again.
    * `:with_response` - return `{:ok, %Isent.Response{}}` (data, status and response headers such as the rate
      limit and `idempotent-replayed`) instead of `{:ok, data}`.
    * `:receive_timeout` - milliseconds per attempt; overrides the client's.
    * `:headers` - extra request headers for this call.
  """
  @type opts :: [
          idempotency_key: String.t(),
          with_response: boolean(),
          receive_timeout: non_neg_integer(),
          headers: [{String.t(), String.t()}] | %{optional(String.t()) => String.t()}
        ]

  @typedoc "A decoded response body (see the module docs)."
  @type data :: map() | binary()

  @typedoc "What every API function returns."
  @type result :: {:ok, data() | Isent.Response.t()} | {:error, Isent.Error.t()}

  @doc """
  Builds a client. See `Isent.Client.new/1` for the options.

      client = Isent.client(api_key: "is_live_...", max_retries: 3)
      Isent.Emails.send(client, %{from: "...", to: "...", subject: "...", text: "..."})
  """
  @spec client(Isent.Client.options()) :: Isent.Client.t()
  def client(options \\ []), do: Isent.Client.new(options)

  @doc "The SDK version, as sent in the `user-agent` header."
  @spec version() :: String.t()
  def version, do: @version
end
