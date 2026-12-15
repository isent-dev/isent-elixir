# isent for Elixir

The official Elixir SDK for the [isent](https://isent.dev) email API: every API operation, safe retries,
automatic idempotency keys, lazy pagination, attachment helpers, webhook verification and a Swoosh adapter.
Built on [Req](https://hexdocs.pm/req). Elixir 1.15+ on OTP 26 or 27.

## Install

```elixir
def deps do
  [
    {:isent, "~> 1.0"}
  ]
end
```

## Configure

```elixir
# config/runtime.exs
config :isent, api_key: System.fetch_env!("ISENT_API_KEY")
```

Without configuration the SDK reads the `ISENT_API_KEY` environment variable. Every option can be set in
`config :isent` or passed to `Isent.client/1`:

| Option             | Default                      |                                                        |
| ------------------ | ---------------------------- | ------------------------------------------------------ |
| `:api_key`         | `ISENT_API_KEY`              | An `is_live_` or `is_test_` key.                       |
| `:base_url`        | `https://api.isent.dev/v1`   | Or `ISENT_BASE_URL`.                                   |
| `:receive_timeout` | `30_000`                     | Milliseconds per attempt.                              |
| `:max_retries`     | `2`                          | Retries after the first attempt, for safe requests.    |
| `:req_options`     | `[]`                         | Extra `Req.new/1` options (`:connect_options`, ...).   |
| `:headers`         | `[]`                         | Headers sent with every request.                       |

## Quickstart

```elixir
{:ok, %{id: id}} =
  Isent.Emails.send(%{
    from: "Acme <hello@mail.acme.com>",
    to: "amira@example.com",
    subject: "Welcome to Acme",
    html: "<p>Welcome!</p>"
  })

{:ok, email} = Isent.Emails.get(id)
email.status
#=> "delivered"
```

Every function takes an optional client first and per-request options last:

```elixir
client = Isent.client(api_key: "is_test_...", max_retries: 3)

Isent.Emails.send(client, params)
Isent.Emails.send(client, params, idempotency_key: "order-1234")
Isent.Contacts.get("amira@example.com")
Isent.Contacts.update(client, "amira@example.com", %{properties: %{"plan" => "pro"}})
```

Params are maps or keyword lists with the API's snake_case names. A function whose params are optional (lists,
`Isent.Broadcasts.send/3`) takes them before the options: `Isent.Emails.list(%{}, with_response: true)`.

The resources mirror the API: `Isent.Emails`, `Isent.ReceivedEmails`
(`Isent.ReceivedEmails.Attachments`), `Isent.Domains`, `Isent.ApiKeys`, `Isent.Contacts`
(`Isent.Contacts.Topics`), `Isent.Segments` (`Isent.Segments.Contacts`), `Isent.Topics`, `Isent.Broadcasts`,
`Isent.Templates`, `Isent.Events`, `Isent.Webhooks` (`Isent.Webhooks.Deliveries`) and `Isent.Suppressions`.
Function names follow the operation ids: `emails.send` is `Isent.Emails.send`, `webhooks.rotateSecret` is
`Isent.Webhooks.rotate_secret`.

### Response data

Attachment downloads return a binary. JSON responses are maps.
Every key the API documents is an atom with exactly the API's name (`:id`, `:created_at`,
`:has_more`). Keys the API adds later arrive as strings until the SDK knows them. Your own data is never turned
into atoms: contact `properties`, email `headers`, template `variables`, segment `filter`, event and delivery
`payload`, and delivery and sandbox event `data` keep string keys. Timestamps are ISO 8601 strings.

Two responses carry a secret and are structs instead, so that `inspect` (and so `IO.inspect`, Logger and crash
reports) shows it as `"[redacted]"`: `Isent.ApiKeys.create` returns an `Isent.ApiKeyCreated` (its `token`), and
`Isent.Webhooks.create` and `Isent.Webhooks.rotate_secret` an `Isent.WebhookWithSecret` (its `signing_secret`). They
read like the maps (`key.token`, `key[:token]`, `%{token: token} = key`; keys the SDK does not know yet are in
`extra`, and readable with `key["new_field"]`) and encode to JSON with the real value. The client's `inspect` never shows its API key either.

## Errors

Functions return `{:ok, data}` or `{:error, %Isent.Error{}}`; the bang variants (`send!/1`, `get!/2`, ...) return
the data or raise the error.

```elixir
case Isent.Emails.send(params) do
  {:ok, %{id: id}} -> {:ok, id}
  {:error, %Isent.Error{name: :validation_error, message: message}} -> {:error, message}
  {:error, %Isent.Error{name: :rate_limit_exceeded, headers: headers}} -> {:retry, headers["retry-after"]}
  {:error, error} -> raise error
end
```

`name` is an atom: the API's error name (`:validation_error`, `:not_found`, `:sending_paused`,
`:monthly_quota_exceeded`, ...; `Isent.Error.api_names/0` lists them) or a client error (`:missing_api_key`,
`:network_error`, `:timeout`, `:unknown_error`). `status_code` is the HTTP status (`nil` when no response
arrived), `request_id` the platform request id to quote to support, and `headers` the error response's headers.

An id that is empty, `.` or `..` raises `ArgumentError` (from the non-bang functions too) and nothing is sent: once
the URL is normalised it would reach another endpoint. Redirects are never followed (the API key would go along): a
3xx answer is an error with that status.

## Retries and idempotency

Requests that are safe to repeat are retried: GETs, and the sends that carry an `Idempotency-Key`. They are
retried on 429, on 5xx other than 501, and on network errors and timeouts, up to `max_retries` times (default 2),
with exponential backoff and full jitter (0.5 s, 1 s, 2 s ... capped at 8 s). A `retry-after` header (seconds or an
HTTP date) is honoured; when it asks for more than 60 seconds the SDK returns the error instead of waiting.

`Isent.Emails.send`, `Isent.Emails.batch` and `Isent.Events.send` get a UUID v7 `Idempotency-Key` automatically,
the same on every retry. Pass your own to make a retry from your side (a job queue, a later process) return the
first response instead of sending twice:

```elixir
Isent.Emails.send(params, idempotency_key: "welcome-#{user.id}")
```

A key can also come as an `Idempotency-Key` header in that call's `headers:`. A blank key counts as none: a UUID v7
is sent instead. An `Idempotency-Key` in the client's `headers:` is never sent (one fixed key would turn every later
send into a replay of the first), and the key is sent once. No other operation sends an `Idempotency-Key`, even when
a call passes one.

### Response headers

Pass `with_response: true` to get an `Isent.Response` with the status and headers:

```elixir
{:ok, %Isent.Response{data: %{id: id}} = response} = Isent.Emails.send(params, with_response: true)

Isent.Response.idempotent_replayed?(response)
#=> false
Isent.Response.rate_limit(response)
#=> %{limit: 10, remaining: 9, reset: 1}
```

## Pagination

Paginated lists (`Isent.Emails`, `Isent.ReceivedEmails`, `Isent.Contacts`, `Isent.Broadcasts`, `Isent.Suppressions`,
`Isent.Webhooks.Deliveries`) have a `stream` function: a lazy `Stream` that fetches the next page only when you
need it, and raises an `Isent.Error` if a page fails.

```elixir
Isent.Contacts.stream(segment_id: "seg_...", limit: 100)
|> Stream.filter(& &1.unsubscribed)
|> Enum.take(500)
```

`list` returns one page (`%{object: "list", has_more: true, data: [...]}`); pass the last id as `after` for the
next.

## Preview a sandbox message

```elixir
{:ok, %{preview: preview, event: event}} =
  Isent.Emails.simulate(
    from: "hello@mail.acme.com",
    to: "amira@example.com",
    subject: "Welcome",
    text: "Hello!",
    event: "email.delivered"
  )
```

## Receiving email

```elixir
{:ok, page} = Isent.ReceivedEmails.list(recipient: "support@example.com", limit: 10)

with [message | _] <- page.data,
     {:ok, email} <- Isent.ReceivedEmails.get(message.id),
     %{id: attachment_id} <- Enum.find(email.attachments, & &1.available) do
  Isent.ReceivedEmails.Attachments.download(email.id, attachment_id)
end
```

Use `query` or `domain_id` to narrow the list. Each download returns the original bytes in memory.
Pass `with_response: true` to access the headers and the binary in `response.data`.

## Attachments

```elixir
Isent.Emails.send(%{
  from: "Acme <billing@mail.acme.com>",
  to: "amira@example.com",
  subject: "Your invoice",
  html: ~s(<img src="cid:logo" alt="Acme">),
  text: "Attached.",
  attachments: [
    Isent.Attachment.from_binary(logo_png, "logo.png", content_id: "logo"),
    Isent.Attachment.from_path!("priv/invoices/2025-12.pdf"),
    Isent.Attachment.from_binary(csv, "usage.csv", content_type: "text/csv"),
    %{url: "https://files.acme.com/terms.pdf"}
  ]
})
```

`from_path/2` returns `{:ok, attachment}` or `{:error, reason}`; the content is base64-encoded and the content
type guessed from the filename. Attachments total at most 3 MB per email.

For an inline image, pass a bare `content_id` of 1–78 characters, optionally ending in `@domain`.
Give each inline attachment a unique ID within the email and omit angle brackets.
Put the `cid:` prefix only in the HTML reference.
`Isent.Emails.get/1` returns each attachment's `contentType` and the `content_id` when supplied.
Batch sends do not support attachments.

An attachment given as `Isent.Attachment.url!("https://...")` (or `%{url: ...}` with optional `filename:`,
`content_type:` and `content_id:`) is downloaded when the email is sent. `Isent.Attachment.from_url/2`
downloads one now.
`%Isent.Attachment{}` structs returned by `from_path/2`, `from_binary/3`, `from_url/2` and `url/2` implement `Inspect`
to redact signed URLs to their origin, URL-derived filenames to `"[from-url]"` and base64 payloads to their character
count in `inspect/1`, `Logger` and crash reports, while caller-owned plain maps (`%{url: ...}`) and encoded wire JSON
payloads retain their literal fields (prefer `Isent.Attachment.url!/2` or `from_url/2` when values may be logged). Only
`http` and `https` URLs are fetched, through at most 10 redirects, never to another scheme or from `https` to `http`; a
body past 3 MB is not read further. A failed download returns an `Isent.Error` named `:invalid_attachment` (`:timeout`
when the server does not answer in time), and the email is not sent.

## Webhooks

isent signs webhooks the [Standard Webhooks](https://www.standardwebhooks.com) way. Verify the raw body before
trusting it:

```elixir
case Isent.Webhooks.verify(raw_body, conn.req_headers, "whsec_...") do
  {:ok, %{type: "email.bounced", data: data}} -> handle_bounce(data)
  {:ok, _event} -> :ok
  {:error, reason} -> {:error, reason}
end
```

`reason` is one of `:missing_headers`, `:invalid_timestamp`, `:timestamp_too_old`, `:timestamp_too_new`
(tolerance 300 s, `tolerance:` to change it), `:invalid_secret`, `:invalid_signature` or `:invalid_payload`.
Several signatures (during a secret rotation) are accepted when one matches; comparison is constant-time.
`Isent.Webhooks.sign/4` makes a signature, for your tests.

### Phoenix

The JSON parser consumes the body, so keep a copy for your webhook route:

```elixir
# lib/my_app_web/endpoint.ex
plug Plug.Parsers,
  parsers: [:urlencoded, :multipart, :json],
  pass: ["*/*"],
  body_reader: {MyAppWeb.CacheBodyReader, :read_body, []},
  json_decoder: Phoenix.json_library()
```

```elixir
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
```

`webhook-id` is the same on every retry and replay of an event: deduplicate on it.

## Swoosh

`Swoosh.Adapters.Isent` is compiled when your app depends on `:swoosh` (1.16 or later). Current Swoosh releases need
Elixir 1.16 or later, so the adapter does too; the rest of the SDK supports Elixir 1.15.

```elixir
# config/runtime.exs
config :my_app, MyApp.Mailer,
  adapter: Swoosh.Adapters.Isent,
  api_key: System.fetch_env!("ISENT_API_KEY")

# the adapter sends through Req, so Swoosh needs no HTTP client of its own
config :swoosh, :api_client, false
```

```elixir
import Swoosh.Email

new()
|> to({"Amira", "amira@example.com"})
|> from({"Acme", "hello@mail.acme.com"})
|> subject("Welcome to Acme")
|> html_body("<p>Welcome!</p>")
|> put_provider_option(:tags, category: "welcome")
|> MyApp.Mailer.deliver()
#=> {:ok, %{id: "em_..."}}
```

It maps `from`, `to`, `cc`, `bcc`, `reply_to`, `subject`, `html_body`, `text_body`, `headers` and `attachments`,
plus the provider options `:tags`, `:scheduled_at`, `:template` and `:idempotency_key`. A Swoosh attachment with
`type: :inline` uses its `:cid` or a valid filename as the inline Content-ID. For a filename that contains
spaces or exceeds 78 characters, set `:cid` explicitly or the file will be sent as a regular attachment.
`deliver_many/2` sends one batch request. An email with attachments or `:scheduled_at` raises an `ArgumentError`
before sending. Use `deliver/2` for those messages. Batch emails must share one idempotency key.

## Contributing

Elixir does not need to be installed: run the checks in Docker from the repository root:

```sh
docker run --rm -v "$PWD":/app -w /app hexpm/elixir:1.19.7-erlang-27.3.4.20-alpine-3.24.4 sh -c '
  mix local.hex --force && mix local.rebar --force && mix deps.get &&
  mix format --check-formatted && mix credo --strict && mix test && MIX_ENV=test mix dialyzer'
```

CI (`.github/workflows/elixir.yml`) runs the same on OTP 26 / Elixir 1.15 and, once the repository is public,
OTP 27 / Elixir 1.19.

- **Shared fixtures.** The tests read the webhook vectors and contract scenarios from `tests/contract/`, so
  run them from a checkout of the whole repository.
- **Contract tests** (tagged `:contract`, excluded by default) run the shared scenarios against a Prism mock of the
  spec, call every operation, and check that the SDK covers every operation and knows every property name:

  ```sh
  ./tests/contract/prism/node_modules/.bin/prism mock -h 0.0.0.0 -p 4010 openapi/isent.openapi.json &
  ISENT_CONTRACT_URL=http://localhost:4010 mix test.contract
  ```

  `ISENT_OPENAPI_PATH` points the spec checks at the OpenAPI document (default `openapi/isent.openapi.json`),
  `ISENT_CONTRACT_SCENARIOS` at another scenarios file.
- **A new API field** needs its name in the known keys in `lib/isent/decoder.ex` (the contract test says which), otherwise it
  arrives as a string key.

## License

MIT
