defmodule Isent.TestHelpers do
  @moduledoc false
  # Helpers for stubbing the API with Req.Test.

  import ExUnit.Assertions

  @doc "A client that talks to the Req.Test stub and records retry waits as `{:slept, ms}` messages."
  def client(opts \\ []) do
    test = self()

    Isent.client(
      Keyword.merge(
        [
          api_key: "is_test_123",
          base_url: "https://api.isent.test/v1",
          req_options: [plug: {Req.Test, Isent.Stub}],
          sleep: fn ms -> Kernel.send(test, {:slept, ms}) end
        ],
        opts
      )
    )
  end

  @doc """
  Answers every request with `status` and `body` (encoded as JSON unless it is a binary) and sends the request to
  the test process as `{:request, map}`.
  """
  def respond(status \\ 200, body \\ %{}, headers \\ []) do
    respond_with(fn _request -> {status, body, headers} end)
  end

  @doc "Answers with the result of `fun.(request)`: `{status, body, headers}`, or `{:transport_error, reason}`."
  def respond_with(fun) do
    test = self()

    Req.Test.stub(Isent.Stub, fn conn ->
      {:ok, raw, conn} = Plug.Conn.read_body(conn)
      request = request(conn, raw)
      Kernel.send(test, {:request, request})
      answer(conn, fun.(request))
    end)
  end

  defp answer(conn, {:transport_error, reason}), do: Req.Test.transport_error(conn, reason)

  defp answer(conn, {status, body, headers}) do
    conn = Plug.Conn.put_resp_content_type(conn, "application/json")
    conn = Enum.reduce(headers, conn, fn {name, value}, conn -> Plug.Conn.put_resp_header(conn, name, value) end)
    body = if is_binary(body), do: body, else: Jason.encode!(body)
    Plug.Conn.send_resp(conn, status, body)
  end

  @doc "Answers the given responses in order, one per request (the last one repeats)."
  def respond_sequence(responses) do
    {:ok, agent} = Agent.start_link(fn -> responses end)

    respond_with(fn _request ->
      Agent.get_and_update(agent, fn
        [last] -> {last, [last]}
        [next | rest] -> {next, rest}
      end)
    end)
  end

  @doc "The requests received so far, oldest first."
  def requests(acc \\ []) do
    receive do
      {:request, request} -> requests([request | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  @doc "The single request received so far."
  def request! do
    assert [request] = requests()
    request
  end

  defp request(conn, raw) do
    %{
      method: conn.method,
      path: conn.request_path,
      raw_path: conn.request_path <> if(conn.query_string == "", do: "", else: "?" <> conn.query_string),
      query: URI.decode_query(conn.query_string),
      headers: Map.new(conn.req_headers),
      raw_body: raw,
      body: if(raw == "", do: nil, else: Jason.decode!(raw))
    }
  end
end
