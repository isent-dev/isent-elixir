defmodule Isent.Webhooks do
  @moduledoc """
  Webhook endpoints (signed event notifications), and verification of the events isent sends to them.

  ## Verifying an event

  isent signs every delivery the [Standard Webhooks](https://www.standardwebhooks.com) way. Verify the raw
  request body, exactly as received, before you trust it:

      case Isent.Webhooks.verify(raw_body, conn.req_headers, "whsec_...") do
        {:ok, %{type: "email.bounced", data: data}} -> handle_bounce(data)
        {:ok, _other} -> :ok
        {:error, reason} -> reject(reason)
      end

  ### Phoenix

  Parsers consume the body, so keep a copy of the raw body for your webhook route. In your endpoint:

      plug Plug.Parsers,
        parsers: [:urlencoded, :multipart, :json],
        pass: ["*/*"],
        body_reader: {MyAppWeb.CacheBodyReader, :read_body, []},
        json_decoder: Phoenix.json_library()

  with a body reader that stores what it reads:

      defmodule MyAppWeb.CacheBodyReader do
        def read_body(conn, opts) do
          case Plug.Conn.read_body(conn, opts) do
            {status, body, conn} when status in [:ok, :more] ->
              {status, body, update_in(conn.assigns[:raw_body], &[body | &1 || []])}

            other ->
              other
          end
        end
      end

  and verify in the controller:

      defmodule MyAppWeb.IsentWebhookController do
        use MyAppWeb, :controller

        def create(conn, _params) do
          raw_body = conn.assigns.raw_body |> Enum.reverse() |> IO.iodata_to_binary()
          secret = Application.fetch_env!(:my_app, :isent_webhook_secret)

          case Isent.Webhooks.verify(raw_body, conn.req_headers, secret) do
            {:ok, event} ->
              MyApp.Webhooks.handle(event)
              send_resp(conn, 200, "")

            {:error, _reason} ->
              send_resp(conn, 400, "")
          end
        end
      end

  `webhook-id` is the same on every retry and replay of an event: deduplicate on it. Answer with any 2xx within
  15 seconds; anything else is retried.
  """

  use Isent.Resource

  alias Isent.Decoder

  operation(:list, id: "webhooks.list", method: :get, path: "/webhooks", doc: "Lists webhook endpoints.")

  operation(:create,
    id: "webhooks.create",
    method: :post,
    path: "/webhooks",
    input: :body,
    as: Isent.WebhookWithSecret,
    doc: """
    Creates a webhook endpoint and returns its signing secret (`signing_secret`), shown only here and by
    `rotate_secret/1`. Counts toward the plan's endpoints. Returns an `Isent.WebhookWithSecret`, whose `inspect`
    redacts the secret.

    Params: `url` (required), `events` (the event types to receive) and `description`.
    """
  )

  operation(:get,
    id: "webhooks.get",
    method: :get,
    path: "/webhooks/{id}",
    args: [:id],
    doc: "Retrieves a webhook endpoint (without its signing secret)."
  )

  operation(:update,
    id: "webhooks.update",
    method: :patch,
    path: "/webhooks/{id}",
    args: [:id],
    input: :body,
    doc: """
    Updates a webhook endpoint: `url`, `events`, `description` or `status`.

    Params: `url`, `events`, `description` and `status` (`enabled` or `disabled`); `nil` clears `description`.
    """
  )

  operation(:delete,
    id: "webhooks.delete",
    method: :delete,
    path: "/webhooks/{id}",
    args: [:id],
    doc: "Deletes a webhook endpoint."
  )

  operation(:rotate_secret,
    id: "webhooks.rotateSecret",
    method: :post,
    path: "/webhooks/{id}/rotate-secret",
    args: [:id],
    as: Isent.WebhookWithSecret,
    doc: """
    Rotates the signing secret. The old secret stops working at once. Returns an `Isent.WebhookWithSecret`, whose
    `inspect` redacts the secret.
    """
  )

  operation(:test,
    id: "webhooks.test",
    method: :post,
    path: "/webhooks/{id}/test",
    args: [:id],
    input: :optional_body,
    doc: """
    Sends one signed sample event right away without retries or affecting endpoint failure status.

    Params: `event` (event type to synthesize; defaults to the endpoint's first subscribed event).
    """
  )

  ## Verification

  @typedoc "Why a webhook did not verify."
  @type verification_error ::
          :missing_headers
          | :invalid_timestamp
          | :timestamp_too_old
          | :timestamp_too_new
          | :invalid_secret
          | :invalid_signature
          | :invalid_payload

  @typedoc """
  Request headers: a map or a list of `{name, value}` pairs (such as `conn.req_headers`), names in any letter
  case. A value may be a list of strings (as `Req` gives them).
  """
  @type headers :: %{optional(String.t()) => String.t() | [String.t()]} | [{String.t(), String.t() | [String.t()]}]

  @typedoc """
  A verified event: `type` (such as `"email.delivered"`), `created_at` and `data`, decoded like every response
  (see `Isent`).
  """
  @type event :: %{required(:type) => String.t(), optional(atom() | String.t()) => term()}

  @default_tolerance 300

  @doc """
  Verifies a webhook request and returns its event.

  `payload` is the raw request body, exactly as received: do not parse and re-encode it. `secret` is the
  endpoint's `whsec_...` signing secret.

  Options:

    * `:tolerance` - seconds the `webhook-timestamp` may differ from now. Default #{@default_tolerance}.
    * `:now` - the current time in Unix seconds, for tests. Default the system clock.

  Returns `{:error, reason}` (see `t:verification_error/0`) when a header is missing, the timestamp is not Unix
  seconds or is outside the tolerance, the secret is not a `whsec_` secret, no `v1` signature matches, or the body
  is not an event. Several space-separated signatures (during a secret rotation) are accepted when one matches.
  Signatures are compared in constant time.
  """
  @spec verify(binary(), headers(), String.t(), tolerance: non_neg_integer(), now: integer()) ::
          {:ok, event()} | {:error, verification_error()}
  def verify(payload, headers, secret, opts \\ []) when is_binary(payload) do
    tolerance = Keyword.get(opts, :tolerance, @default_tolerance)
    now = Keyword.get_lazy(opts, :now, fn -> System.system_time(:second) end)

    with {:ok, id, timestamp, signature} <- signature_headers(headers),
         :ok <- check_timestamp(timestamp, now, tolerance),
         {:ok, key} <- secret_key(secret),
         :ok <- check_signature(signature, hmac(key, id, timestamp, payload)) do
      decode_event(payload)
    end
  end

  @doc """
  The `webhook-signature` value (`v1,<base64>`) for a payload: for your tests, or to sign events yourself.

      Isent.Webhooks.sign("msg_123", System.system_time(:second), ~s({"type":"email.sent"}), "whsec_...")

  Raises `ArgumentError` when the secret is not a `whsec_` secret.
  """
  @spec sign(String.t(), integer() | String.t(), binary(), String.t()) :: String.t()
  def sign(id, timestamp, payload, secret) do
    case secret_key(secret) do
      {:ok, key} ->
        "v1," <> Base.encode64(hmac(key, id, to_string(timestamp), payload))

      {:error, :invalid_secret} ->
        raise ArgumentError, "the signing secret is not a whsec_ secret (base64 after the prefix)"
    end
  end

  defp signature_headers(headers) do
    grouped = group_headers(headers)
    signature = grouped |> Map.get("webhook-signature", []) |> Enum.join(" ") |> String.trim()

    with {:ok, id} <- single_header(Map.get(grouped, "webhook-id", []), :invalid_signature),
         {:ok, timestamp} <- single_header(Map.get(grouped, "webhook-timestamp", []), :invalid_timestamp),
         {:ok, clean_id, clean_ts} <- non_blank_headers(id, timestamp, signature) do
      {:ok, clean_id, clean_ts, signature}
    end
  end

  defp group_headers(headers) do
    Enum.reduce(headers, %{}, fn {name, value}, acc ->
      key = name |> to_string() |> String.downcase()
      vals = header_list(value)
      if vals == [], do: acc, else: Map.update(acc, key, vals, &(&1 ++ vals))
    end)
  end

  defp header_list(nil), do: []
  defp header_list(list) when is_list(list), do: list |> Enum.reject(&is_nil/1) |> Enum.map(&to_string/1)
  defp header_list(other), do: [to_string(other)]

  defp single_header([], _dup_error), do: {:error, :missing_headers}
  defp single_header([value], _dup_error), do: {:ok, value}
  defp single_header(_many, dup_error), do: {:error, dup_error}

  defp non_blank_headers(id, timestamp, signature) do
    trimmed_ts = String.trim(timestamp)

    cond do
      id == "" or trimmed_ts == "" or signature == "" -> {:error, :missing_headers}
      String.match?(id, ~r/[,\s]/) -> {:error, :invalid_signature}
      true -> {:ok, id, trimmed_ts}
    end
  end

  defp check_timestamp(timestamp, now, tolerance) do
    if timestamp =~ ~r/\A\d+\z/ do
      age = now - String.to_integer(timestamp)

      cond do
        age > tolerance -> {:error, :timestamp_too_old}
        -age > tolerance -> {:error, :timestamp_too_new}
        true -> :ok
      end
    else
      {:error, :invalid_timestamp}
    end
  end

  defp secret_key(secret) when is_binary(secret) do
    raw = String.replace_prefix(secret, "whsec_", "")

    case Base.decode64(raw) do
      {:ok, key} when key != "" -> {:ok, key}
      _ -> {:error, :invalid_secret}
    end
  end

  defp secret_key(_secret), do: {:error, :invalid_secret}

  defp hmac(key, id, timestamp, payload), do: :crypto.mac(:hmac, :sha256, key, [id, ?., timestamp, ?., payload])

  defp check_signature(header, expected) do
    normalized = Regex.replace(~r/([A-Za-z0-9]+,[^\s,]+)\s*,\s*(?=[A-Za-z0-9]+,)/, header, "\\1 ")

    matched =
      normalized
      |> String.split(~r/\s+/, trim: true)
      |> Enum.reduce(false, fn entry, matched ->
        with ["v1", value] <- String.split(entry, ",", parts: 2),
             {:ok, candidate} <- Base.decode64(value),
             true <- byte_size(candidate) == byte_size(expected) do
          :crypto.hash_equals(candidate, expected) or matched
        else
          _ -> matched
        end
      end)

    if matched, do: :ok, else: {:error, :invalid_signature}
  end

  defp decode_event(payload) do
    case Jason.decode(payload) do
      {:ok, %{"type" => type} = event} when is_binary(type) -> {:ok, Decoder.decode(event)}
      _ -> {:error, :invalid_payload}
    end
  end
end

defmodule Isent.Webhooks.Deliveries do
  @moduledoc "Deliveries to a webhook endpoint. A delivery's `payload` (the event as sent) is a string-keyed map."

  use Isent.Resource

  operation(:list,
    id: "webhooks.deliveries.list",
    method: :get,
    path: "/webhooks/{id}/deliveries",
    args: [:id],
    input: :query,
    stream: :stream,
    doc: "One page of an endpoint's deliveries, newest first, with response status and body. Params: `limit`, `after`."
  )

  operation(:replay,
    id: "webhooks.deliveries.replay",
    method: :post,
    path: "/webhooks/{id}/deliveries/{deliveryId}/replay",
    args: [:id, :delivery_id],
    doc: "Sends the same event again (same `webhook-id`) as a new delivery."
  )
end
