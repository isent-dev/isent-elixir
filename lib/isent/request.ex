defmodule Isent.Request do
  @moduledoc false
  # The HTTP core: builds the request, sends it with Req, retries when safe, and shapes the result.

  alias Isent.{Client, Decoder, Error, Response, UUID}

  # Full jitter over 0.5 s, 1 s, 2 s ... capped at 8 s. A retry-after over 60 s is not waited for.
  @backoff_base_ms 500
  @backoff_cap_ms 8_000
  @max_retry_after_ms 60_000

  @typedoc "An operation, as the resource modules describe it."
  @type operation :: %{
          required(:method) => :get | :post | :patch | :delete,
          required(:path) => String.t(),
          required(:input) => :none | :body | :query,
          required(:response) => :json | :binary,
          required(:idempotent) => boolean(),
          optional(:prepare) => :email | :batch | :simulation | nil,
          optional(:as) => module() | nil
        }

  @doc false
  @spec call(Client.t(), operation(), [String.t()], term(), keyword()) :: Isent.result()
  def call(%Client{api_key: key}, _operation, _path_args, _input, _opts) when key in [nil, ""] do
    {:error,
     %Error{
       name: :missing_api_key,
       message:
         "Missing API key. Pass api_key: to Isent.client/1, set config :isent, :api_key, or set the ISENT_API_KEY environment variable.",
       status_code: nil
     }}
  end

  def call(%Client{} = client, operation, path_args, input, opts) do
    case prepare(Map.get(operation, :prepare), input, client, opts) do
      {:ok, input} -> send_request(client, operation, path_args, input, opts)
      {:error, %Error{}} = error -> error
    end
  end

  defp send_request(client, operation, path_args, input, opts) do
    # A blank key counts as none: one is generated, so a retried send always carries a key.
    idempotency_key =
      if operation.idempotent do
        nonblank(Keyword.get(opts, :idempotency_key)) ||
          nonblank(opts |> Keyword.get(:headers, []) |> lowercase_headers() |> header("idempotency-key")) ||
          UUID.v7()
      end

    req = build(client, operation, path_args, input, opts, idempotency_key)
    retryable = operation.method == :get or idempotency_key != nil
    max_retries = if retryable, do: client.max_retries, else: 0

    case run(req, client, max_retries, 0, operation.response) do
      {:ok, %Response{} = response} ->
        response = %{response | data: shape(Map.get(operation, :as), response.data)}
        if Keyword.get(opts, :with_response, false), do: {:ok, response}, else: {:ok, response.data}

      {:error, %Error{}} = error ->
        error
    end
  end

  @doc false
  @spec stream(Client.t(), operation(), [String.t()], term(), keyword()) :: Enumerable.t()
  def stream(%Client{} = client, operation, path_args, params, opts) do
    params = normalize_query(params)
    opts = Keyword.delete(opts, :with_response)

    Stream.resource(
      fn -> {:next, Map.get(params, "after")} end,
      fn
        :done ->
          {:halt, :done}

        {:next, cursor} ->
          page_params = if cursor, do: Map.put(params, "after", cursor), else: Map.delete(params, "after")

          case call(client, operation, path_args, page_params, opts) do
            {:ok, %{data: items} = page} when is_list(items) ->
              {items, next_cursor(page, items)}

            {:ok, _other} ->
              raise Error, name: :unknown_error, message: "The API answered a list without data.", status_code: 200

            {:error, error} ->
              raise error
          end
      end,
      fn _ -> :ok end
    )
  end

  defp next_cursor(%{has_more: true}, [_ | _] = items) do
    case List.last(items) do
      %{id: id} when is_binary(id) -> {:next, id}
      _ -> :done
    end
  end

  defp next_cursor(_page, _items), do: :done

  # A response holding a secret becomes its struct, whose `inspect` redacts the secret (`Isent.SecretData`).
  defp shape(module, %{} = data) when is_atom(module) and not is_nil(module), do: module.from_data(data)
  defp shape(_module, data), do: data

  ## Building

  @recipients [:to, :cc, :bcc, :reply_to]

  # An email's recipient fields are always sent as lists, also for one address, and its `%{url: ...}` attachments
  # are downloaded now, with the call's timeout and the client's transport.
  defp prepare(:email, input, client, opts) do
    email = recipients(normalize(input))

    download = [
      receive_timeout: Keyword.get(opts, :receive_timeout, client.receive_timeout),
      req_options: client.req_options
    ]

    case attachments_key(email) do
      nil ->
        {:ok, email}

      key ->
        with {:ok, attachments} <- Isent.Attachment.resolve(Map.fetch!(email, key), download),
             do: {:ok, Map.put(email, key, attachments)}
    end
  end

  defp prepare(:batch, emails, _client, _opts) when is_list(emails) do
    emails
    |> Enum.map(&normalize/1)
    |> Enum.with_index()
    |> Enum.map(fn {email, index} ->
      refuse_in_batch(email, index)
      recipients(email)
    end)
    |> then(&{:ok, &1})
  end

  defp prepare(:simulation, input, _client, _opts) do
    {:ok, Map.new(input, &template_variables/1)}
  end

  defp prepare(_prepare, input, _client, _opts), do: {:ok, input}

  defp attachments_key(%{attachments: _}), do: :attachments
  defp attachments_key(%{"attachments" => _}), do: "attachments"
  defp attachments_key(_email), do: nil

  # The API refuses attachments and scheduling in a batch: refused here, before anything is sent.
  defp refuse_in_batch(%{} = email, index) do
    for {key, value} <- email, to_string(key) in ["attachments", "scheduled_at"], value not in [nil, []] do
      raise ArgumentError, "email #{index}: #{key} is not supported in a batch; send that email with Isent.Emails.send"
    end

    :ok
  end

  defp refuse_in_batch(_email, _index), do: :ok

  defp recipients(%{} = email) do
    Map.new(email, fn {key, value} ->
      if is_binary(value) and recipient?(key), do: {key, [value]}, else: {key, value}
    end)
  end

  defp recipients(other), do: other

  defp recipient?(key) when is_atom(key), do: key in @recipients
  defp recipient?(key) when is_binary(key), do: key in ~w(to cc bcc reply_to)
  defp recipient?(_key), do: false

  defp nonblank(value) when is_binary(value), do: if(String.trim(value) == "", do: nil, else: value)
  defp nonblank(_value), do: nil

  defp header(headers, name) do
    case List.keyfind(headers, name, 0) do
      {_name, value} -> value
      nil -> nil
    end
  end

  # Only the idempotent sends carry an Idempotency-Key, their own (set below): a client-wide one would make every later
  # send a replay of the first, and no other operation takes one.
  defp without_idempotency_key(headers), do: Enum.reject(headers, fn {name, _} -> name == "idempotency-key" end)

  defp build(client, operation, path_args, input, opts, idempotency_key) do
    accept = if operation.response == :binary, do: "application/octet-stream", else: "application/json"

    headers =
      [{"accept", accept}, {"user-agent", "isent-elixir/#{Isent.version()}"}] ++
        without_idempotency_key(lowercase_headers(client.headers)) ++
        without_idempotency_key(opts |> Keyword.get(:headers, []) |> lowercase_headers()) ++
        [{"authorization", "Bearer #{client.api_key}"}] ++
        if(idempotency_key, do: [{"idempotency-key", idempotency_key}], else: [])

    {body, query} =
      case operation.input do
        :body when not is_nil(input) -> {encode_body(input), []}
        :query -> {nil, query_list(input)}
        _ -> {nil, []}
      end

    headers = if body, do: headers ++ [{"content-type", "application/json"}], else: headers

    [retry: false, decode_body: false, receive_timeout: client.receive_timeout, redirect: false]
    |> Keyword.merge(client.req_options)
    |> Keyword.merge(
      method: operation.method,
      url: client.base_url <> path(operation.path, path_args),
      headers: dedupe_headers(headers),
      receive_timeout: Keyword.get(opts, :receive_timeout, client.receive_timeout)
    )
    |> then(&if(body, do: Keyword.put(&1, :body, body), else: &1))
    |> then(&if(query == [], do: &1, else: Keyword.put(&1, :params, query)))
    |> Req.new()
  end

  # Later values win; Req would send both.
  defp dedupe_headers(headers) do
    headers
    |> Enum.reverse()
    |> Enum.uniq_by(fn {name, _} -> name end)
    |> Enum.reverse()
  end

  defp lowercase_headers(headers), do: Enum.map(headers, fn {k, v} -> {String.downcase(to_string(k)), v} end)

  @doc false
  @spec path(String.t(), [String.t()]) :: String.t()
  def path(template, args) do
    template
    |> String.split("/")
    |> Enum.map_reduce(args, fn
      "{" <> _ = _placeholder, [arg | rest] -> {encode_segment(arg), rest}
      segment, rest -> {segment, rest}
    end)
    |> elem(0)
    |> Enum.join("/")
  end

  # `@` and `+` stay readable in paths (contacts and suppressions by email address). An empty id, `.` and `..` are
  # refused before any request: a URL resolver would turn the last two into another endpoint.
  defp encode_segment(segment) do
    case to_string(segment) do
      "" -> raise ArgumentError, "an id cannot be empty"
      dots when dots in [".", ".."] -> raise ArgumentError, "#{inspect(dots)} is not a valid id"
      value -> URI.encode(value, &(URI.char_unreserved?(&1) or &1 in [?@, ?+]))
    end
  end

  defp encode_body(input) do
    case Jason.encode(normalize(input)) do
      {:ok, json} -> json
      {:error, error} -> raise ArgumentError, "the request body cannot be encoded as JSON: #{Exception.message(error)}"
    end
  end

  # The fields the API takes as JSON objects: an empty keyword list there is an empty object (`headers: []` is `{}`).
  # A send and a simulation take variable values as an object. A template defines its variables as a list.
  @object_fields ~w(headers properties filter payload template)

  @doc false
  # Keyword lists become maps at any depth, so `template: [id: "welcome"]` works; other lists stay lists. An empty
  # keyword list becomes `{}` only on the request's own object fields (a body's, or each email's in a batch), never
  # inside free-form data such as a `payload`.
  @spec normalize(term()) :: term()
  def normalize(input) do
    case deep(input) do
      %{} = fields when not is_struct(fields) -> request_fields(fields)
      list when is_list(list) -> Enum.map(list, &request_item/1)
      value -> value
    end
  end

  defp request_item(%{} = fields) when not is_struct(fields), do: request_fields(fields)
  defp request_item(value), do: value

  defp request_fields(fields), do: Map.new(fields, fn {key, value} -> {key, object_field(key, value)} end)

  defp object_field(key, value) do
    case {field_name(key), value} do
      {name, []} when name in @object_fields -> %{}
      {"template", %{} = template} -> Map.new(template, &template_variables/1)
      {_name, value} -> value
    end
  end

  defp deep([{key, _} | _] = list) when is_atom(key) do
    if Keyword.keyword?(list), do: Map.new(list, fn {k, v} -> {k, deep(v)} end), else: Enum.map(list, &deep/1)
  end

  defp deep(list) when is_list(list), do: Enum.map(list, &deep/1)
  defp deep(%_{} = struct), do: struct
  defp deep(map) when is_map(map), do: Map.new(map, fn {k, v} -> {k, deep(v)} end)
  defp deep(value), do: value

  defp template_variables({key, []} = field), do: if(field_name(key) == "variables", do: {key, %{}}, else: field)
  defp template_variables(field), do: field

  defp field_name(key) when is_atom(key), do: Atom.to_string(key)
  defp field_name(key) when is_binary(key), do: key
  defp field_name(_key), do: nil

  defp normalize_query(nil), do: %{}
  defp normalize_query(params), do: Map.new(params, fn {k, v} -> {to_string(k), v} end)

  defp query_list(params) do
    for {key, value} <- normalize_query(params), not is_nil(value), do: {key, query_value(value)}
  end

  defp query_value(%DateTime{} = value), do: DateTime.to_iso8601(value)
  defp query_value(value) when is_atom(value), do: Atom.to_string(value)
  defp query_value(value), do: to_string(value)

  ## Sending

  defp run(req, client, max_retries, attempt, format) do
    outcome = attempt(req, format)

    case retry_delay(outcome, attempt, attempt < max_retries) do
      nil ->
        finish(outcome)

      delay ->
        client.sleep.(delay)
        run(req, client, max_retries, attempt + 1, format)
    end
  end

  # Milliseconds to wait before the next attempt, or nil to stop: transport failures and 429/5xx (not 501) are
  # retried while retries are left, honouring retry-after unless it is over 60 s.
  defp retry_delay(_outcome, _attempt, false = _can_retry), do: nil
  defp retry_delay({:failure, _error}, attempt, true), do: backoff_delay(attempt)

  defp retry_delay({:response, status, {:error, _}, retry_after}, attempt, true)
       when status == 429 or (status >= 500 and status != 501) do
    cond do
      retry_after == nil -> backoff_delay(attempt)
      retry_after <= @max_retry_after_ms -> retry_after
      true -> nil
    end
  end

  defp retry_delay(_outcome, _attempt, true), do: nil

  defp finish({:failure, error}), do: {:error, error}
  defp finish({:response, _status, result, _retry_after}), do: result

  defp attempt(req, format) do
    case Req.request(req) do
      {:ok, %Req.Response{} = response} -> {:response, response.status, result(response, format), retry_after(response)}
      {:error, exception} -> {:failure, transport_error(exception, req)}
    end
  end

  # Even an empty file or a file containing valid JSON must arrive byte for byte. Errors still use JSON.
  defp result(%Req.Response{status: status, body: body} = response, :binary) when status in 200..299 do
    {:ok, %Response{data: IO.iodata_to_binary(body || ""), status: status, headers: headers(response)}}
  end

  defp result(%Req.Response{status: status, body: body} = response, _format) do
    headers = headers(response)
    body = if is_binary(body), do: body, else: IO.iodata_to_binary(body || "")

    parsed =
      if String.trim(body) == "" do
        {:ok, nil}
      else
        Jason.decode(body)
      end

    if status in 200..299 do
      success(parsed, status, headers)
    else
      {:error, api_error(status, parsed, headers)}
    end
  end

  defp success({:ok, json}, status, headers),
    do: {:ok, %Response{data: Decoder.decode(json), status: status, headers: headers}}

  defp success({:error, _}, status, headers) do
    {:error,
     %Error{
       name: :unknown_error,
       message: "The API answered with a body that is not JSON.",
       status_code: status,
       request_id: request_id(headers),
       headers: headers
     }}
  end

  # The status is the HTTP status: the body's `statusCode` only repeats it.
  defp api_error(status, {:ok, %{"name" => name, "message" => message}}, headers)
       when is_binary(name) and is_binary(message) do
    %Error{
      name: Error.name_from_string(name),
      message: message,
      status_code: status,
      request_id: request_id(headers),
      headers: headers
    }
  end

  defp api_error(status, _parsed, headers) do
    %Error{
      name: :unknown_error,
      message: "The API answered #{status} without an error body.",
      status_code: status,
      request_id: request_id(headers),
      headers: headers
    }
  end

  defp request_id(headers), do: headers["x-request-id"] || headers["x-vercel-id"]

  defp headers(%Req.Response{headers: headers}) do
    Map.new(headers, fn
      {name, values} when is_list(values) -> {String.downcase(name), Enum.join(values, ", ")}
      {name, value} -> {String.downcase(name), value}
    end)
  end

  defp transport_error(%{reason: :timeout} = exception, req) do
    %Error{
      name: :timeout,
      message: "No answer within #{req.options[:receive_timeout]} ms (#{Exception.message(exception)}).",
      status_code: nil
    }
  end

  defp transport_error(exception, _req) do
    %Error{name: :network_error, message: "The request failed: #{Exception.message(exception)}", status_code: nil}
  end

  ## Retry timing

  @doc false
  @spec backoff_delay(non_neg_integer(), (-> float())) :: non_neg_integer()
  def backoff_delay(attempt, random \\ &:rand.uniform/0) do
    trunc(random.() * min(@backoff_cap_ms, @backoff_base_ms * Integer.pow(2, attempt)))
  end

  defp retry_after(response) do
    case Req.Response.get_header(response, "retry-after") do
      [value | _] -> parse_retry_after(value)
      [] -> nil
    end
  end

  @doc false
  # `retry-after` in milliseconds, from seconds or an HTTP date in any of its three forms (RFC 9110, 5.6.7:
  # IMF-fixdate, RFC 850 and asctime), always GMT; nil when absent or unreadable.
  @spec parse_retry_after(String.t() | nil, DateTime.t()) :: non_neg_integer() | nil
  def parse_retry_after(value, now \\ DateTime.utc_now())
  def parse_retry_after(nil, _now), do: nil

  def parse_retry_after(value, now) do
    value = String.trim(value)

    case Float.parse(value) do
      {seconds, ""} -> max(0, round(seconds * 1000))
      _ -> parse_http_date(value, now)
    end
  end

  @months ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)
  @time "(\\d{2}:\\d{2}:\\d{2})"
  # IMF-fixdate: Sun, 06 Nov 1994 08:49:37 GMT
  @imf_fixdate ~r/^[A-Za-z]{3}, (\d{2}) ([A-Za-z]{3}) (\d{4}) #{@time} GMT$/
  # RFC 850: Sunday, 06-Nov-94 08:49:37 GMT
  @rfc850 ~r/^[A-Za-z]+, (\d{2})-([A-Za-z]{3})-(\d{2}) #{@time} GMT$/
  # asctime: Sun Nov  6 08:49:37 1994
  @asctime ~r/^[A-Za-z]{3} ([A-Za-z]{3}) +(\d{1,2}) #{@time} (\d{4})$/

  defp parse_http_date(value, now) do
    parts =
      case {Regex.run(@imf_fixdate, value), Regex.run(@rfc850, value), Regex.run(@asctime, value)} do
        {[_, day, month, year, time], _, _} -> {day, month, String.to_integer(year), time}
        {_, [_, day, month, year, time], _} -> {day, month, two_digit_year(String.to_integer(year), now), time}
        {_, _, [_, month, day, time, year]} -> {day, month, String.to_integer(year), time}
        _ -> nil
      end

    with {day, month, year, time} <- parts,
         index when is_integer(index) <- Enum.find_index(@months, &(&1 == month)),
         {:ok, date} <- Date.new(year, index + 1, String.to_integer(day)),
         {:ok, time} <- Time.from_iso8601(time),
         {:ok, date} <- DateTime.new(date, time, "Etc/UTC") do
      max(0, DateTime.diff(date, now, :millisecond))
    else
      _ -> nil
    end
  end

  # RFC 9110: a two-digit year that would be more than 50 years in the future is in the past century.
  defp two_digit_year(year, now) do
    full = div(now.year, 100) * 100 + year
    if full > now.year + 50, do: full - 100, else: full
  end
end
