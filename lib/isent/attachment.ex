defmodule Isent.Attachment do
  @moduledoc """
  Builds email attachments: the file content base64-encoded, with its filename and content type.

      Isent.Emails.send(%{
        from: "Acme <billing@mail.acme.com>",
        to: "amira@example.com",
        subject: "Your invoice",
        text: "Attached.",
        attachments: [
          Isent.Attachment.from_path!("priv/invoices/2025-12.pdf"),
          Isent.Attachment.from_binary(csv, "usage.csv")
        ]
      })

  The content type is guessed from the filename (via `MIME`) unless you pass `:content_type`. Attachments of
  one email total at most 3 MB. For an inline image, pass `content_id: "logo"` and use
  `<img src="cid:logo">` in your HTML. Give each attachment a unique ID of 1–78 characters per message,
  optionally ending in `@domain`. Omit angle brackets and the `cid:` prefix from the ID itself.

  An attachment can also come from a URL: `from_url/2` downloads it now, `url/2` (and `url!/2`) builds an
  `%Isent.Attachment{}` downloaded when `Isent.Emails.send/3` sends, and plain `%{url: "https://..."}` maps work too.
  `%Isent.Attachment{}` implements `Inspect` so `inspect/1`, `Logger` and crash reports redact signed URLs to their
  origin (`https://files.acme.com`), URL-derived filenames to `"[from-url]"`, and base64 payloads to their character
  length, while `Jason.Encoder` / `JSON.Encoder` emit the wire JSON with the optional `content_id`.
  Caller-owned plain maps (`%{url: ...}`) and encoded wire JSON payloads retain their literal fields; use
  `Isent.Attachment.url!/2` or `from_url/2` when values may be inspected or logged. Only `http` and `https` URLs are
  fetched; at most 10 redirects are followed, each checked before it is followed: never to another scheme, never from
  `https` to `http`. A body past the 3 MB limit is not read further.
  """

  @behaviour Access

  alias Isent.Error

  @fields [:filename, :content, :content_type, :content_id, :url]
  defstruct @fields ++ [url_derived_filename: false]

  @type t :: %__MODULE__{
          filename: String.t() | nil,
          content: String.t() | nil,
          content_type: String.t() | nil,
          content_id: String.t() | nil,
          url: String.t() | nil,
          url_derived_filename: boolean()
        }

  # The API's limit for an email's attachments: a download stops past it.
  @max_bytes 3 * 1024 * 1024
  @max_redirects 10
  # Transport options of a client's `req_options` a download uses (never its base URL, headers or auth).
  @transport_options [:plug, :adapter, :finch, :connect_options, :inet6, :pool_timeout]

  @typedoc """
  Options:

    * `:filename` - the name the recipient sees. Default: the file's basename (`from_path/2` only).
    * `:content_type` - default: guessed from the filename.
    * `:content_id` - optional bare Content-ID for inline attachments.
  """
  @type options :: [filename: String.t(), content_type: String.t(), content_id: String.t()]

  @typedoc """
  Options of `from_url/2`:

    * `:filename` - default: the URL's last path segment, decoded.
    * `:content_type` - default: the response's `content-type`, else guessed from the filename.
    * `:content_id` - optional bare Content-ID for inline attachments.
    * `:receive_timeout` - milliseconds to wait for the server. Default: 30000.
    * `:req_options` - transport options for `Req` (`:plug`, `:adapter`, `:finch`, `:connect_options`, `:inet6`,
      `:pool_timeout`); others are ignored.
  """
  @type url_options :: [
          filename: String.t(),
          content_type: String.t(),
          content_id: String.t(),
          receive_timeout: non_neg_integer(),
          req_options: keyword()
        ]

  @doc """
  Reads a file and returns it as an attachment, or `{:error, reason}` when the file cannot be read.
  """
  @spec from_path(Path.t(), options()) :: {:ok, t()} | {:error, File.posix()}
  def from_path(path, opts \\ []) do
    with {:ok, content} <- File.read(path) do
      filename = Keyword.get_lazy(opts, :filename, fn -> Path.basename(path) end)
      {:ok, from_binary(content, filename, opts)}
    end
  end

  @doc "Like `from_path/2`, but returns the attachment or raises a `File.Error`."
  @spec from_path!(Path.t(), options()) :: t()
  def from_path!(path, opts \\ []) do
    case from_path(path, opts) do
      {:ok, attachment} -> attachment
      {:error, reason} -> raise File.Error, reason: reason, action: "read file", path: IO.chardata_to_string(path)
    end
  end

  @doc """
  An attachment from bytes in memory.

      Isent.Attachment.from_binary("id,count\\n1,2\\n", "usage.csv")
      #=> #Isent.Attachment<filename: "usage.csv", content_type: "text/csv", content: "<20 base64 chars>">
  """
  @spec from_binary(binary(), String.t(), options()) :: t()
  def from_binary(content, filename, opts \\ []) when is_binary(content) and is_binary(filename) do
    %__MODULE__{
      filename: filename,
      content: Base.encode64(content),
      content_id: Keyword.get(opts, :content_id),
      content_type: Keyword.get_lazy(opts, :content_type, fn -> MIME.from_path(filename) end)
    }
  end

  @doc """
  Builds a deferred URL attachment downloaded when `Isent.Emails.send/3` sends, whose `inspect/1` shows only the URL's
  origin (omitting userinfo, path tokens, signed queries and fragments).
  """
  @spec url(String.t() | URI.t(), options()) :: {:ok, t()} | {:error, Error.t()}
  def url(raw_url, opts \\ []) do
    with {:ok, uri} <- parse_url(raw_url) do
      {:ok,
       %__MODULE__{
         url: URI.to_string(uri),
         filename: Keyword.get(opts, :filename),
         content_type: Keyword.get(opts, :content_type),
         content_id: Keyword.get(opts, :content_id),
         url_derived_filename: not Keyword.has_key?(opts, :filename)
       }}
    end
  end

  @doc "Like `url/2`, but returns the `%Isent.Attachment{}` or raises the `Isent.Error`."
  @spec url!(String.t() | URI.t(), options()) :: t()
  def url!(raw_url, opts \\ []) do
    case url(raw_url, opts) do
      {:ok, attachment} -> attachment
      {:error, error} -> raise error
    end
  end

  @doc """
  Downloads a URL now and returns it as an attachment, or `{:error, %Isent.Error{}}`: `:timeout` when the server
  does not answer in time, `:invalid_attachment` for any other failure (not an `http` or `https` URL, a redirect to
  another scheme or from `https` to `http`, more than 10 redirects, an answer other than 2xx, a body over 3 MB).

      {:ok, attachment} = Isent.Attachment.from_url("https://files.acme.com/invoices/2025-12.pdf")
  """
  @spec from_url(String.t() | URI.t(), url_options()) :: {:ok, t()} | {:error, Error.t()}
  def from_url(url, opts \\ []) do
    with {:ok, uri} <- parse_url(url),
         {:ok, body, response_type} <- download(uri, uri, opts, 0),
         {:ok, filename} <- url_filename(uri, opts) do
      type = Keyword.get(opts, :content_type) || response_type
      derived = not Keyword.has_key?(opts, :filename)
      bin_opts = Keyword.take(opts, [:content_id])
      bin_opts = if type, do: [{:content_type, type} | bin_opts], else: bin_opts
      {:ok, %{from_binary(body, filename, bin_opts) | url_derived_filename: derived}}
    end
  end

  @doc "Like `from_url/2`, but returns the attachment or raises the `Isent.Error`."
  @spec from_url!(String.t() | URI.t(), url_options()) :: t()
  def from_url!(url, opts \\ []) do
    case from_url(url, opts) do
      {:ok, attachment} -> attachment
      {:error, error} -> raise error
    end
  end

  @doc false
  # The attachments of an email to send, with every `%{url: ...}` one downloaded; the first failure stops.
  @spec resolve(term(), keyword()) :: {:ok, term()} | {:error, Error.t()}
  def resolve(attachments, opts) when is_list(attachments) do
    Enum.reduce_while(attachments, {:ok, []}, fn attachment, {:ok, done} ->
      case resolve_one(attachment, opts) do
        {:ok, attachment} -> {:cont, {:ok, [attachment | done]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, done} -> {:ok, Enum.reverse(done)}
      error -> error
    end
  end

  def resolve(attachments, _opts), do: {:ok, attachments}

  defp resolve_one(%__MODULE__{url: url} = attachment, opts) when is_binary(url) do
    given =
      [filename: attachment.filename, content_type: attachment.content_type, content_id: attachment.content_id]
      |> Enum.reject(fn {_k, v} -> is_nil(v) end)

    from_url(url, given ++ opts)
  end

  defp resolve_one(%__MODULE__{} = attachment, _opts), do: {:ok, attachment}

  defp resolve_one(%{} = attachment, opts) do
    case Enum.find(attachment, fn {key, _} -> key in [:url, "url"] end) do
      nil ->
        {:ok, attachment}

      {_key, url} ->
        given =
          for {key, value} <- attachment,
              to_string(key) in ["filename", "content_type", "content_id"],
              value != nil,
              do: {String.to_existing_atom(to_string(key)), value}

        from_url(url, given ++ opts)
    end
  end

  defp resolve_one(attachment, _opts), do: {:ok, attachment}

  @doc false
  # The transport options of a client's `req_options` a download uses.
  @spec transport_options(keyword()) :: keyword()
  def transport_options(req_options), do: Keyword.take(req_options, @transport_options)

  defp invalid(message), do: {:error, %Error{name: :invalid_attachment, message: message, status_code: nil}}

  defp shown_url(%URI{} = uri) do
    URI.to_string(%URI{uri | userinfo: nil, path: nil, query: nil, fragment: nil})
  end

  defp shown_raw_url(raw) when is_binary(raw) do
    case URI.new(raw) do
      {:ok, %URI{scheme: scheme, host: host} = uri} when scheme in ["http", "https"] and host not in [nil, ""] ->
        shown_url(uri)

      _ ->
        "<invalid-url>"
    end
  end

  defp parse_url(%URI{} = uri), do: parse_url(URI.to_string(uri))

  defp parse_url(url) when is_binary(url) do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host} = uri} when scheme in ["http", "https"] and host not in [nil, ""] ->
        {:ok, uri}

      _ ->
        invalid("The attachment URL #{shown_raw_url(url)} is not an absolute http(s) URL.")
    end
  end

  defp parse_url(_url), do: invalid("The attachment URL <invalid-url> is not an absolute http(s) URL.")

  # GETs the URL, following redirects itself: each is checked before it is followed.
  defp download(start, uri, opts, hops) do
    case fetch(start, uri, opts) do
      {:redirect, _location} when hops >= @max_redirects ->
        invalid("Could not fetch the attachment #{shown_url(start)}: more than #{@max_redirects} redirects.")

      {:redirect, location} ->
        with {:ok, next} <- redirect(start, uri, location), do: download(start, next, opts, hops + 1)

      result ->
        result
    end
  end

  defp redirect(start, from, location) do
    case URI.new(location) do
      {:ok, relative} ->
        next = URI.merge(from, relative)

        cond do
          next.scheme not in ["http", "https"] or next.host in [nil, ""] ->
            invalid(
              "Could not fetch the attachment #{shown_url(start)}: it redirects to #{next.scheme || "an invalid URL"}, which is not followed."
            )

          from.scheme == "https" and next.scheme == "http" ->
            invalid(
              "Could not fetch the attachment #{shown_url(start)}: it redirects from https to http, which is not followed."
            )

          true ->
            {:ok, next}
        end

      {:error, _} ->
        invalid("Could not fetch the attachment #{shown_url(start)}: it redirects to an invalid URL.")
    end
  end

  defp fetch(start, uri, opts) do
    timeout = Keyword.get(opts, :receive_timeout, 30_000)

    request =
      opts
      |> Keyword.get(:req_options, [])
      |> transport_options()
      |> Keyword.merge(
        method: :get,
        url: URI.to_string(uri),
        headers: [{"user-agent", "isent-elixir/#{Isent.version()}"}],
        receive_timeout: timeout,
        retry: false,
        redirect: false,
        decode_body: false,
        compressed: false,
        into: &collect/2
      )
      |> Req.new()

    case Req.request(request) do
      {:ok, response} ->
        answer(start, response)

      {:error, %{reason: :timeout}} ->
        {:error, timeout_error(start, timeout)}

      {:error, _exception} ->
        invalid("Could not fetch the attachment #{shown_url(start)}.")
    end
  rescue
    _ ->
      invalid("Could not fetch the attachment #{shown_url(start)}.")
  end

  # Keeps a 2xx body until it passes the limit (declared or read), then stops reading.
  defp collect({:data, data}, {request, %Req.Response{status: status} = response}) when status in 200..299 do
    size = Req.Response.get_private(response, :isent_size, 0) + byte_size(data)

    if size > @max_bytes or declared_size(response) > @max_bytes do
      {:halt, {request, Req.Response.put_private(response, :isent_too_large, true)}}
    else
      response = Req.Response.put_private(response, :isent_size, size)
      {:cont, {request, %{response | body: [response.body, data]}}}
    end
  end

  defp collect({:data, _data}, acc), do: {:cont, acc}

  defp declared_size(response) do
    with [value | _] <- Req.Response.get_header(response, "content-length"),
         {size, ""} <- Integer.parse(String.trim(value)) do
      size
    else
      _ -> 0
    end
  end

  defp answer(uri, %Req.Response{status: status} = response) when is_integer(status) and status in 100..999 do
    location = List.first(Req.Response.get_header(response, "location"))

    cond do
      Req.Response.get_private(response, :isent_too_large) ->
        invalid("The attachment #{shown_url(uri)} is larger than 3 MB, the API's limit for an email's attachments.")

      status in 300..399 and is_binary(location) ->
        {:redirect, location}

      status in 200..299 and declared_size(response) > @max_bytes ->
        invalid("The attachment #{shown_url(uri)} is larger than 3 MB, the API's limit for an email's attachments.")

      status in 200..299 ->
        {:ok, IO.iodata_to_binary(response.body), media_type(response)}

      true ->
        invalid("Could not fetch the attachment #{shown_url(uri)}: HTTP #{status}.")
    end
  end

  defp answer(uri, %Req.Response{}) do
    invalid("Could not fetch the attachment #{shown_url(uri)}.")
  end

  defp media_type(response) do
    case Req.Response.get_header(response, "content-type") do
      [value | _] ->
        value |> String.split(";") |> hd() |> String.trim() |> then(&if(&1 == "", do: nil, else: &1))

      [] ->
        nil
    end
  end

  defp timeout_error(uri, timeout) do
    %Error{
      name: :timeout,
      message: "Downloading the attachment #{shown_url(uri)} took over #{timeout} ms.",
      status_code: nil
    }
  end

  defp url_filename(uri, opts) do
    filename =
      Keyword.get_lazy(opts, :filename, fn ->
        segment = (uri.path || "") |> String.split("/", trim: true) |> List.last() || ""

        try do
          URI.decode(segment)
        rescue
          ArgumentError -> segment
        end
      end)

    if filename in [nil, ""],
      do: invalid("The attachment #{shown_url(uri)} needs a filename: pass :filename."),
      else: {:ok, filename}
  end

  @impl Access
  def fetch(%__MODULE__{} = attachment, key) when key in @fields,
    do: Map.fetch(attachment, key)

  def fetch(%__MODULE__{}, _key), do: :error

  @impl Access
  def get_and_update(%__MODULE__{} = attachment, key, fun)
      when key in @fields do
    current = Map.get(attachment, key)

    case fun.(current) do
      {get, value} ->
        updated = Map.put(attachment, key, value)
        updated = if key == :filename, do: %{updated | url_derived_filename: false}, else: updated
        {get, updated}

      :pop ->
        {current, Map.put(attachment, key, nil)}
    end
  end

  def get_and_update(%__MODULE__{}, key, _fun),
    do: raise(KeyError, key: key, term: __MODULE__)

  @impl Access
  def pop(%__MODULE__{} = attachment, key) when key in @fields,
    do: {Map.get(attachment, key), Map.put(attachment, key, nil)}

  def pop(%__MODULE__{} = attachment, _key), do: {nil, attachment}

  @doc false
  @spec to_wire_map(t()) :: map()
  def to_wire_map(%__MODULE__{url: url}) when is_binary(url) do
    raise ArgumentError,
          "the URL attachment #{shown_raw_url(url)} must be downloaded through Isent.Emails.send/3 before JSON encoding"
  end

  def to_wire_map(%__MODULE__{} = attachment) do
    base = %{filename: attachment.filename, content: attachment.content}
    base = if is_nil(attachment.content_type), do: base, else: Map.put(base, :content_type, attachment.content_type)
    if is_nil(attachment.content_id), do: base, else: Map.put(base, :content_id, attachment.content_id)
  end

  @doc false
  @spec shown_fields(t()) :: keyword()
  def shown_fields(%__MODULE__{url: url} = attachment) when is_binary(url) do
    [
      url: shown_raw_url(url),
      filename: attachment.filename,
      content_type: attachment.content_type,
      content_id: attachment.content_id
    ]
    |> Enum.reject(fn {_k, v} -> is_nil(v) end)
  end

  def shown_fields(%__MODULE__{} = attachment) do
    shown_name =
      if attachment.url_derived_filename and is_binary(attachment.filename) and attachment.filename != "",
        do: "[from-url]",
        else: attachment.filename

    shown_content =
      if is_binary(attachment.content),
        do: "<#{byte_size(attachment.content)} base64 chars>",
        else: nil

    [
      filename: shown_name,
      content_type: attachment.content_type,
      content_id: attachment.content_id,
      content: shown_content
    ]
    |> Enum.reject(fn {_k, v} -> is_nil(v) end)
  end

  defimpl Inspect do
    import Inspect.Algebra

    @spec inspect(Isent.Attachment.t(), Inspect.Opts.t()) :: Inspect.Algebra.t()
    def inspect(attachment, opts) do
      concat(["#Isent.Attachment<", to_doc(Isent.Attachment.shown_fields(attachment), opts), ">"])
    end
  end

  defimpl Jason.Encoder do
    @spec encode(Isent.Attachment.t(), Jason.Encode.opts()) :: iodata()
    def encode(attachment, opts), do: Jason.Encode.map(Isent.Attachment.to_wire_map(attachment), opts)
  end

  if Code.ensure_loaded?(JSON.Encoder) do
    defimpl JSON.Encoder do
      @spec encode(Isent.Attachment.t(), JSON.encoder()) :: iodata()
      def encode(attachment, encoder), do: JSON.Encoder.encode(Isent.Attachment.to_wire_map(attachment), encoder)
    end
  end
end
