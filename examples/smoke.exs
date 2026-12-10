# The live smoke test: sends one email with an is_test_ key and reads it back, with this SDK.
#
#     export ISENT_API_KEY=is_test_... ISENT_SMOKE_FROM="Smoke <smoke@your-verified-domain>"
#     mix run examples/smoke.exs
#
# Sends one email, replays the send with the same Idempotency-Key, then reads the email back. Exits non-zero on any
# failure; skips (exit 0) when ISENT_API_KEY is not set. Only is_test_ keys are accepted. ISENT_BASE_URL points it at
# another API; with ISENT_SMOKE_MOCK=1 (a mock such as Prism, which answers with example data) it checks only that
# every call succeeds.

defmodule Isent.Smoke do
  @moduledoc false

  def main do
    case System.get_env("ISENT_API_KEY", "") do
      "" -> IO.puts("smoke: ISENT_API_KEY is not set; skipping the live smoke test.")
      key -> run(key)
    end
  rescue
    _ -> fail("smoke API call failed.")
  catch
    _, _ -> fail("smoke API call failed.")
  end

  defp run(key) do
    unless String.starts_with?(key, "is_test_"),
      do: fail("ISENT_API_KEY must be an is_test_ key; the smoke test never uses live keys.")

    from = System.get_env("ISENT_SMOKE_FROM", "")

    if from == "",
      do: fail("ISENT_SMOKE_FROM is not set: a sender on a verified domain, e.g. Smoke <smoke@mail.example.com>.")

    to = with "" <- System.get_env("ISENT_SMOKE_TO", ""), do: from
    mock? = System.get_env("ISENT_SMOKE_MOCK") == "1"
    client = Isent.client(api_key: key)
    stamp = DateTime.to_iso8601(DateTime.utc_now())
    subject = "isent SDK smoke #{stamp}"

    params = %{
      from: from,
      to: to,
      subject: subject,
      text: "Sent by the isent Elixir SDK smoke test at #{stamp}.",
      tags: [%{name: "source", value: "sdk-smoke"}]
    }

    id = send_twice(client, params, [idempotency_key: "smoke-elixir-#{stamp}", with_response: true], mock?)
    email = check("emails.get", read_back(client, id, 0))
    unless mock?, do: compare(email, id, subject, to)
    IO.puts("smoke: read back email")
    IO.puts("smoke: ok")
  end

  # Sends the email, then replays the send with the same Idempotency-Key.
  defp send_twice(client, params, opts, mock?) do
    id = response_id(check("emails.send", Isent.Emails.send(client, params, opts)))
    if not is_binary(id) or id == "", do: fail("emails.send returned no id.")
    IO.puts("smoke: sent email")

    replay = check("the replay", Isent.Emails.send(client, params, opts))
    verify_replay(replay, id, mock?)

    IO.puts("smoke: replay returned the same email")
    id
  end

  defp response_id(%Isent.Response{data: data}) when is_map(data), do: Map.get(data, :id)
  defp response_id(_), do: nil

  defp verify_replay(_replay, _id, true), do: :ok

  defp verify_replay(replay, id, false) do
    if response_id(replay) != id, do: fail("the replay returned a different email id.")

    unless match?(%Isent.Response{}, replay) and Isent.Response.idempotent_replayed?(replay),
      do: fail("the replay did not answer idempotent-replayed: true.")
  end

  defp compare(%{} = email, id, subject, to) do
    if Map.get(email, :id) != id, do: fail("emails.get returned a different email id.")
    if Map.get(email, :subject) != subject, do: fail("emails.get returned a different subject.")

    unless has_expected_recipient?(Map.get(email, :to), to),
      do: fail("emails.get did not include the expected recipient.")
  end

  defp compare(_email, _id, _subject, _to), do: fail("emails.get returned an invalid response.")

  def has_expected_recipient?(recipients, to) when is_list(recipients) and is_binary(to) do
    expected = extract_mailbox(to)
    expected != "" and recipients != [] and all_valid_and_includes?(recipients, expected)
  end

  def has_expected_recipient?(_recipients, _to), do: false

  defp all_valid_and_includes?(recipients, expected) do
    parsed = Enum.map(recipients, fn addr -> if is_binary(addr), do: extract_mailbox(addr), else: "" end)
    Enum.all?(parsed, &(&1 != "")) and expected in parsed
  end

  @atom "[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]++"
  @domain_label "[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?"
  @domain_name "#{@domain_label}(?:[ \\t]*+\\.[ \\t]*+#{@domain_label})*+"
  @quoted_str "\"(?:\\\\.|[^\"\\\\])*+\""
  @local_word "(?:#{@quoted_str}|#{@atom})"
  @local_word_re Regex.compile!(@local_word)
  @local_part "#{@local_word}(?:[ \\t]*+\\.[ \\t]*+#{@local_word})*+"
  @domain_lit "\\[(?:\\\\.|[^\\[\\]\\\\])++\\]"
  @domain_only Regex.compile!("\\A#{@domain_name}\\z")
  @obs_route Regex.compile!("\\A[ \\t,]*+@(?<route>(?:#{@quoted_str}|#{@domain_lit}|[^\":\\[])*+):(?<rest>.*)\\z", "s")
  @obs_phrase "[ \\t]*+(?:#{@local_word}(?:#{@local_word}|\\.|[ \\t])*+)?"
  @angle Regex.compile!(
           "\\A(?<display>#{@obs_phrase})" <>
             "<(?<addr>(?:#{@quoted_str}|#{@domain_lit}|[^\"<> ;\\[]| )++)>\\z"
         )
  @bare Regex.compile!("\\A(?:#{@quoted_str}|#{@domain_lit}|[^\",;<>\\[])++\\z")
  @addr_spec Regex.compile!(
               "\\A[ \\t]*+(?<local>#{@local_part})[ \\t]*+@[ \\t]*+" <>
                 "(?<domain>#{@domain_name}|#{@domain_lit})[ \\t]*+\\z"
             )

  def extract_mailbox(raw) when is_binary(raw) do
    with {:ok, unfolded} <- unfold_fws(raw),
         {:ok, cleaned} <- strip_comments(unfolded),
         false <- cleaned == "",
         {:ok, addr} <- unwrap_angle(cleaned),
         {:ok, local, domain} <- split_addr_spec(addr) do
      "#{String.downcase(local)}@#{String.downcase(domain)}"
    else
      _ -> ""
    end
  end

  def extract_mailbox(_), do: ""

  defp unfold_fws(""), do: :error

  defp unfold_fws(raw) do
    cond do
      not ascii_fws_bytes?(raw) ->
        :error

      Regex.match?(~r/(?:^|[^\\])(?:\\\\)*\\\r/, raw) ->
        :error

      true ->
        unfolded = Regex.replace(~r/\r\n(?=[ \t])/, raw, "")
        if String.contains?(unfolded, ["\r", "\n"]), do: :error, else: {:ok, unfolded}
    end
  end

  defp ascii_fws_bytes?(<<>>), do: true

  defp ascii_fws_bytes?(<<b, rest::binary>>)
       when b in [?\t, ?\n, ?\r] or (b >= 0x20 and b <= 0x7E),
       do: ascii_fws_bytes?(rest)

  defp ascii_fws_bytes?(_), do: false

  defp trim_ascii_ws(str) do
    len = byte_size(str)
    first = skip_leading_ws(str, 0, len)
    last = skip_trailing_ws(str, first, len)
    binary_part(str, first, last - first)
  end

  defp skip_leading_ws(str, idx, len) when idx < len do
    if :binary.at(str, idx) in [?\s, ?\t] do
      skip_leading_ws(str, idx + 1, len)
    else
      idx
    end
  end

  defp skip_leading_ws(_str, idx, _len), do: idx

  defp skip_trailing_ws(str, first, last) when last > first do
    if :binary.at(str, last - 1) in [?\s, ?\t] do
      skip_trailing_ws(str, first, last - 1)
    else
      last
    end
  end

  defp skip_trailing_ws(_str, _first, last), do: last

  defp trim_leading_route(<<ch, rest::binary>>) when ch in [?\s, ?\t, ?,] do
    trim_leading_route(rest)
  end

  defp trim_leading_route(rest), do: rest

  defp strip_comments(raw), do: walk_comment_bytes(raw, 0, false, false, [])

  defp walk_comment_bytes(<<>>, 0, false, false, acc) do
    {:ok, acc |> Enum.reverse() |> IO.iodata_to_binary() |> trim_ascii_ws()}
  end

  defp walk_comment_bytes(<<>>, _depth, _quotes?, _lit?, _acc), do: :error
  defp walk_comment_bytes(<<"\\">>, _depth, _quotes?, _lit?, _acc), do: :error

  defp walk_comment_bytes(<<"\\", _esc, rest::binary>>, depth, quotes?, lit?, acc) when depth > 0,
    do: walk_comment_bytes(rest, depth, quotes?, lit?, acc)

  defp walk_comment_bytes(<<"(", rest::binary>>, depth, quotes?, lit?, acc) when depth > 0,
    do: walk_comment_bytes(rest, depth + 1, quotes?, lit?, acc)

  defp walk_comment_bytes(<<")", rest::binary>>, 1, quotes?, lit?, acc),
    do: walk_comment_bytes(rest, 0, quotes?, lit?, [" " | acc])

  defp walk_comment_bytes(<<")", rest::binary>>, depth, quotes?, lit?, acc) when depth > 1,
    do: walk_comment_bytes(rest, depth - 1, quotes?, lit?, acc)

  defp walk_comment_bytes(<<_ch, rest::binary>>, depth, quotes?, lit?, acc) when depth > 0,
    do: walk_comment_bytes(rest, depth, quotes?, lit?, acc)

  defp walk_comment_bytes(<<"\\", esc, rest::binary>>, 0, true, false, acc),
    do: walk_comment_bytes(rest, 0, true, false, [<<esc>>, "\\" | acc])

  defp walk_comment_bytes(<<"\"", rest::binary>>, 0, true, false, acc),
    do: walk_comment_bytes(rest, 0, false, false, ["\"" | acc])

  defp walk_comment_bytes(<<ch, rest::binary>>, 0, true, false, acc),
    do: walk_comment_bytes(rest, 0, true, false, [<<ch>> | acc])

  defp walk_comment_bytes(<<"[", _rest::binary>>, 0, false, true, _acc), do: :error

  defp walk_comment_bytes(<<"\\", esc, rest::binary>>, 0, false, true, acc),
    do: walk_comment_bytes(rest, 0, false, true, [<<esc>>, "\\" | acc])

  defp walk_comment_bytes(<<"]", rest::binary>>, 0, false, true, acc),
    do: walk_comment_bytes(rest, 0, false, false, ["]" | acc])

  defp walk_comment_bytes(<<ch, rest::binary>>, 0, false, true, acc),
    do: walk_comment_bytes(rest, 0, false, true, [<<ch>> | acc])

  defp walk_comment_bytes(<<"(", rest::binary>>, 0, false, false, acc),
    do: walk_comment_bytes(rest, 1, false, false, acc)

  defp walk_comment_bytes(<<ch, _rest::binary>>, 0, false, false, _acc) when ch in [?), ?]],
    do: :error

  defp walk_comment_bytes(<<"\"", rest::binary>>, 0, false, false, acc),
    do: walk_comment_bytes(rest, 0, true, false, ["\"" | acc])

  defp walk_comment_bytes(<<"[", rest::binary>>, 0, false, false, acc),
    do: walk_comment_bytes(rest, 0, false, true, ["[" | acc])

  defp walk_comment_bytes(<<ch, rest::binary>>, 0, false, false, acc),
    do: walk_comment_bytes(rest, 0, false, false, [<<ch>> | acc])

  defp unwrap_angle(cleaned) do
    cond do
      captures = Regex.named_captures(@angle, cleaned) -> strip_obs_route(captures["addr"])
      Regex.match?(@bare, cleaned) -> {:ok, cleaned}
      true -> :error
    end
  end

  defp strip_obs_route(inner) do
    if String.starts_with?(trim_leading_route(inner), "@") do
      parse_obs_route(inner)
    else
      {:ok, inner}
    end
  end

  @obs_hop_greedy Regex.compile!("(?:#{@domain_lit}|[^,\\[])++")

  defp parse_obs_route(inner) do
    with %{"route" => route, "rest" => rest} <- Regex.named_captures(@obs_route, inner),
         hops <- Regex.scan(@obs_hop_greedy, "@" <> route) |> Enum.map(&hd/1),
         statuses <- Enum.map(hops, &valid_route_hop?/1),
         true <- Enum.all?(statuses, &(&1 != false)) and Enum.member?(statuses, true) do
      {:ok, rest}
    else
      _ -> :error
    end
  end

  defp valid_route_hop?(raw_hop) do
    hop = trim_ascii_ws(raw_hop)
    validate_trimmed_hop(hop)
  end

  defp validate_trimmed_hop(""), do: :empty

  defp validate_trimmed_hop(<<"@", rest::binary>>) do
    dom = trim_ascii_ws(rest)
    valid_hop_domain?(dom)
  end

  defp validate_trimmed_hop(_other), do: false

  defp valid_hop_domain?(<<"[", _::binary>> = dom) do
    String.ends_with?(dom, "]") and match?({:ok, _}, normalize_domain(dom))
  end

  defp valid_hop_domain?(dom), do: Regex.match?(@domain_only, dom)

  defp split_addr_spec(addr) do
    with %{"local" => local, "domain" => domain} <- Regex.named_captures(@addr_spec, addr),
         {:ok, norm_domain} <- normalize_domain(domain) do
      {:ok, unquote_local(local), norm_domain}
    else
      _ -> :error
    end
  end

  defp normalize_domain(<<"[", rest::binary>>) do
    body = binary_part(rest, 0, byte_size(rest) - 1)
    walk_domain_literal(body, [])
  end

  defp normalize_domain(domain), do: {:ok, String.replace(domain, [" ", "\t"], "")}

  defp walk_domain_literal(<<>>, []), do: :error

  defp walk_domain_literal(<<>>, acc),
    do: {:ok, "[#{acc |> Enum.reverse() |> IO.iodata_to_binary()}]"}

  defp walk_domain_literal(<<ch, _rest::binary>>, _acc) when ch in [?[, ?]], do: :error
  defp walk_domain_literal(<<"\\">>, _acc), do: :error

  defp walk_domain_literal(<<"\\", esc, rest::binary>>, acc)
       when esc == ?\t or (esc >= 0x20 and esc <= 0x7E) do
    piece = if esc in [?\s, ?\t, ?[, ?], ?\\], do: [<<esc>>, "\\"], else: [<<esc>>]
    walk_domain_literal(rest, piece ++ acc)
  end

  defp walk_domain_literal(<<"\\", _esc, _rest::binary>>, _acc), do: :error

  defp walk_domain_literal(<<ch, rest::binary>>, acc) when ch in [?\s, ?\t],
    do: walk_domain_literal(rest, acc)

  defp walk_domain_literal(<<ch, rest::binary>>, acc) when ch >= 0x21 and ch <= 0x7E,
    do: walk_domain_literal(rest, [<<ch>> | acc])

  defp walk_domain_literal(_other, _acc), do: :error

  defp unquote_local(local) do
    @local_word_re
    |> Regex.scan(local)
    |> Enum.map_join(".", fn [word] -> unquote_word(word) end)
  end

  defp unquote_word(<<"\"", rest::binary>>) do
    inner = binary_part(rest, 0, byte_size(rest) - 1)
    Regex.replace(~r/\\(.)/, inner, "\\1")
  end

  defp unquote_word(word), do: word

  defp read_back(client, id, attempt) do
    case Isent.Emails.get(client, id) do
      {:error, %Isent.Error{name: :not_found}} when attempt < 9 ->
        Process.sleep(1_000)
        read_back(client, id, attempt + 1)

      result ->
        result
    end
  end

  defp check(_what, {:ok, data}), do: data

  defp check(what, {:error, %Isent.Error{}}) do
    fail("#{what} failed.")
  end

  defp fail(message) do
    IO.puts(:stderr, "smoke: FAIL #{message}")
    System.halt(1)
  end
end

if System.get_env("ISENT_SMOKE_LOAD_ONLY") != "1", do: Isent.Smoke.main()
