if Code.ensure_loaded?(Swoosh.Adapter) do
  defmodule Swoosh.Adapters.Isent do
    @moduledoc """
    A [Swoosh](https://hexdocs.pm/swoosh) adapter that sends through the isent API.

    Compiled only when your application depends on `:swoosh`.

        # config/runtime.exs
        config :my_app, MyApp.Mailer,
          adapter: Swoosh.Adapters.Isent,
          api_key: System.fetch_env!("ISENT_API_KEY")

    Every `Isent.Client` option works here (`:api_key`, `:base_url`, `:receive_timeout`, `:max_retries`,
    `:req_options`, `:headers`); without `:api_key` the adapter uses `config :isent, :api_key` or
    `ISENT_API_KEY`. Swoosh's own `api_client` setting is not used: requests go through `Req`.

    ## What is sent

    `from`, `to`, `cc`, `bcc`, `reply_to`, `subject`, `html_body`, `text_body`, `headers` and `attachments`
    are sent. For `type: :inline`, the adapter uses the attachment's `:cid` or its filename if it is a valid ID.
    If a filename cannot serve as an ID, pass `:cid` explicitly to display the attachment inline.
    Use a bare ID such as `"logo"` and reference it with `<img src="cid:logo">`. Provider options:

      * `:tags` - a list of `%{name: ..., value: ...}`, or a map or keyword list of name to value;
      * `:scheduled_at` - an ISO 8601 string, a `DateTime`, or text such as `"in 1 hour"`;
      * `:template` - `%{id: "welcome", variables: %{...}}`, instead of a body;
      * `:idempotency_key` - instead of the generated UUID v7.

    Example:

        new()
        |> to({"Amira", "amira@example.com"})
        |> from({"Acme", "hello@mail.acme.com"})
        |> subject("Welcome to Acme")
        |> html_body("<p>Welcome!</p>")
        |> put_provider_option(:tags, category: "welcome")
        |> MyApp.Mailer.deliver()
        #=> {:ok, %{id: "em_..."}}

    `deliver_many/2` sends one batch request (up to 100 emails) and returns `{:ok, [%{id: ...}, ...]}` in order. A
    batch takes no attachments and no `:scheduled_at`: an email with either raises an `ArgumentError` before anything
    is sent (deliver it with `deliver/2`). The batch has one idempotency key: the `:idempotency_key` its emails
    give (emails giving different keys raise an `ArgumentError`), or a generated one.

    The adapter needs Elixir 1.16 or later, as Swoosh does.
    """

    use Swoosh.Adapter, required_config: []

    alias Swoosh.Email

    @client_options [:api_key, :base_url, :receive_timeout, :max_retries, :req_options, :headers]

    @reserved_headers ~w(
      from sender to cc bcc reply-to subject date message-id
      content-type content-transfer-encoding mime-version return-path dkim-signature
    )
    @reserved_header_prefixes ["resent-", "x-ses-"]

    @impl true
    @spec deliver(Email.t(), keyword()) :: {:ok, %{id: String.t()}} | {:error, Isent.Error.t()}
    def deliver(%Email{} = email, config \\ []) do
      opts = request_opts(email)

      case Isent.Emails.send(client(config), params(email), opts) do
        {:ok, %{id: id}} -> {:ok, %{id: id}}
        {:error, error} -> {:error, error}
      end
    end

    @impl true
    @spec deliver_many([Email.t()], keyword()) :: {:ok, [%{id: String.t()}]} | {:error, Isent.Error.t()}
    def deliver_many(emails, config \\ [])
    def deliver_many([], _config), do: {:ok, []}

    def deliver_many(emails, config) when is_list(emails) do
      emails |> Enum.with_index() |> Enum.each(&refuse_in_batch/1)
      opts = batch_opts(emails)

      case Isent.Emails.batch(client(config), Enum.map(emails, &params/1), opts) do
        {:ok, %{data: results}} -> {:ok, Enum.map(results, &%{id: &1.id})}
        {:error, error} -> {:error, error}
      end
    end

    @doc false
    @spec params(Email.t()) :: map()
    def params(%Email{} = email) do
      %{
        from: email.from && mailbox(email.from),
        to: Enum.map(email.to, &mailbox/1),
        cc: Enum.map(email.cc, &mailbox/1),
        bcc: Enum.map(email.bcc, &mailbox/1),
        reply_to: reply_to(email.reply_to),
        subject: email.subject,
        html: email.html_body,
        text: email.text_body,
        headers: headers(email.headers),
        attachments: Enum.map(email.attachments, &attachment/1),
        tags: tags(email.provider_options[:tags]),
        scheduled_at: email.provider_options[:scheduled_at],
        template: email.provider_options[:template]
      }
      |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
      |> Map.new()
    end

    defp client(config), do: config |> Keyword.take(@client_options) |> Isent.Client.new()

    # The API refuses attachments and scheduling in a batch: refused here, before anything is sent.
    defp refuse_in_batch({%Email{} = email, index}) do
      if email.attachments != [] do
        raise ArgumentError,
              "email #{index}: attachments are not supported in a batch; deliver that email with deliver/2"
      end

      if email.provider_options[:scheduled_at] != nil do
        raise ArgumentError,
              "email #{index}: scheduled_at is not supported in a batch; deliver that email with deliver/2"
      end
    end

    # One request, one key: the one the emails give, never one email's key for the others' different ones.
    defp batch_opts(emails) do
      case emails |> Enum.map(&request_opts/1) |> Enum.reject(&(&1 == [])) |> Enum.uniq() do
        [] -> []
        [opts] -> opts
        _ -> raise ArgumentError, "the emails of a batch give different :idempotency_key values; a batch has one key"
      end
    end

    defp request_opts(%Email{provider_options: options}) do
      case options[:idempotency_key] do
        nil -> []
        key -> [idempotency_key: key]
      end
    end

    defp mailbox({name, address}) when name in [nil, ""], do: address
    defp mailbox({name, address}), do: "#{quote_name(name)} <#{address}>"
    defp mailbox(address) when is_binary(address), do: address

    # A display name with specials must be a quoted string (RFC 5322).
    defp quote_name(name) do
      if String.match?(name, ~r/[()<>\[\]:;@\\,."]/) do
        ~s("#{String.replace(name, ~r/(["\\])/, "\\\\\\1")}")
      else
        name
      end
    end

    defp reply_to(nil), do: nil
    defp reply_to(list) when is_list(list), do: Enum.map(list, &mailbox/1)
    defp reply_to(one), do: [mailbox(one)]

    defp headers(headers) when is_map(headers) do
      headers
      |> Enum.reject(fn {name, _value} -> reserved_header?(name) end)
      |> Map.new()
    end

    defp headers(_), do: nil

    defp reserved_header?(name) do
      lower = name |> to_string() |> String.downcase()
      lower in @reserved_headers or Enum.any?(@reserved_header_prefixes, &String.starts_with?(lower, &1))
    end

    defp attachment(%Swoosh.Attachment{} = attachment) do
      %{
        filename: attachment.filename,
        content: Swoosh.Attachment.get_content(attachment, :base64),
        content_type: attachment.content_type,
        content_id: content_id(attachment)
      }
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
      |> Map.new()
    end

    # Swoosh fills in the filename as the CID for path attachments, but leaves it nil for in-memory files.
    defp content_id(%{type: :inline, cid: cid, filename: filename}) when not is_nil(cid) and cid != filename, do: cid

    defp content_id(%{type: :inline, filename: filename}) when is_binary(filename) and byte_size(filename) in 1..78 do
      if Regex.match?(~r/\A[A-Za-z0-9._+-]+(?:@[A-Za-z0-9.-]+)?\z/, filename), do: filename
    end

    defp content_id(_attachment), do: nil

    defp tags(nil), do: nil

    defp tags(tags) when is_map(tags) or is_list(tags) do
      Enum.map(tags, fn
        %{name: name, value: value} -> %{name: to_string(name), value: to_string(value)}
        %{"name" => name, "value" => value} -> %{name: to_string(name), value: to_string(value)}
        {name, value} -> %{name: to_string(name), value: to_string(value)}
      end)
    end
  end
end
