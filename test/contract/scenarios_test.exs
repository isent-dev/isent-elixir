defmodule Isent.ContractScenariosTest do
  # The shared, language-neutral scenarios (tests/contract/scenarios.json, see tests/contract/README.md), run against
  # a Prism mock of the spec. Tagged :contract; run with `ISENT_CONTRACT_URL=http://localhost:4010 mix test.contract`.
  use ExUnit.Case, async: true

  @moduletag :contract

  @scenarios_path Enum.find(
                    [
                      System.get_env("ISENT_CONTRACT_SCENARIOS"),
                      "tests/contract/scenarios.json"
                    ],
                    &(&1 && File.exists?(&1))
                  )
  @external_resource @scenarios_path
  @scenarios @scenarios_path |> File.read!() |> Jason.decode!() |> Map.fetch!("scenarios")

  # operationId => {module, function, path parameters in path order, input}
  @operations %{
    "emails.send" => {Isent.Emails, :send, [], :body},
    "emails.batch" => {Isent.Emails, :batch, [], :body},
    "emails.list" => {Isent.Emails, :list, [], :query},
    "emails.get" => {Isent.Emails, :get, ["id"], :none},
    "emails.update" => {Isent.Emails, :update, ["id"], :body},
    "emails.cancel" => {Isent.Emails, :cancel, ["id"], :none},
    "emails.simulate" => {Isent.Emails, :simulate, [], :body},
    "receivedEmails.list" => {Isent.ReceivedEmails, :list, [], :query},
    "receivedEmails.get" => {Isent.ReceivedEmails, :get, ["id"], :none},
    "receivedEmails.attachments.download" =>
      {Isent.ReceivedEmails.Attachments, :download, ["id", "attachment_id"], :none},
    "domains.list" => {Isent.Domains, :list, [], :none},
    "domains.create" => {Isent.Domains, :create, [], :body},
    "domains.get" => {Isent.Domains, :get, ["id"], :none},
    "domains.update" => {Isent.Domains, :update, ["id"], :body},
    "domains.delete" => {Isent.Domains, :delete, ["id"], :none},
    "domains.verify" => {Isent.Domains, :verify, ["id"], :none},
    "apiKeys.list" => {Isent.ApiKeys, :list, [], :none},
    "apiKeys.create" => {Isent.ApiKeys, :create, [], :body},
    "apiKeys.delete" => {Isent.ApiKeys, :delete, ["id"], :none},
    "contacts.list" => {Isent.Contacts, :list, [], :query},
    "contacts.create" => {Isent.Contacts, :create, [], :body},
    "contacts.get" => {Isent.Contacts, :get, ["id"], :none},
    "contacts.update" => {Isent.Contacts, :update, ["id"], :body},
    "contacts.delete" => {Isent.Contacts, :delete, ["id"], :none},
    "contacts.topics.list" => {Isent.Contacts.Topics, :list, ["id"], :none},
    "contacts.topics.update" => {Isent.Contacts.Topics, :update, ["id"], :body},
    "segments.list" => {Isent.Segments, :list, [], :none},
    "segments.create" => {Isent.Segments, :create, [], :body},
    "segments.get" => {Isent.Segments, :get, ["id"], :none},
    "segments.update" => {Isent.Segments, :update, ["id"], :body},
    "segments.delete" => {Isent.Segments, :delete, ["id"], :none},
    "segments.contacts.add" => {Isent.Segments.Contacts, :add, ["id"], :body},
    "segments.contacts.remove" => {Isent.Segments.Contacts, :remove, ["id", "contactId"], :none},
    "topics.list" => {Isent.Topics, :list, [], :none},
    "topics.create" => {Isent.Topics, :create, [], :body},
    "topics.get" => {Isent.Topics, :get, ["id"], :none},
    "topics.update" => {Isent.Topics, :update, ["id"], :body},
    "topics.delete" => {Isent.Topics, :delete, ["id"], :none},
    "broadcasts.list" => {Isent.Broadcasts, :list, [], :query},
    "broadcasts.create" => {Isent.Broadcasts, :create, [], :body},
    "broadcasts.get" => {Isent.Broadcasts, :get, ["id"], :none},
    "broadcasts.update" => {Isent.Broadcasts, :update, ["id"], :body},
    "broadcasts.delete" => {Isent.Broadcasts, :delete, ["id"], :none},
    "broadcasts.cancel" => {Isent.Broadcasts, :cancel, ["id"], :none},
    "broadcasts.send" => {Isent.Broadcasts, :send, ["id"], :body},
    "templates.list" => {Isent.Templates, :list, [], :none},
    "templates.create" => {Isent.Templates, :create, [], :body},
    "templates.get" => {Isent.Templates, :get, ["id"], :none},
    "templates.update" => {Isent.Templates, :update, ["id"], :body},
    "templates.delete" => {Isent.Templates, :delete, ["id"], :none},
    "templates.publish" => {Isent.Templates, :publish, ["id"], :none},
    "events.send" => {Isent.Events, :send, [], :body},
    "webhooks.list" => {Isent.Webhooks, :list, [], :none},
    "webhooks.create" => {Isent.Webhooks, :create, [], :body},
    "webhooks.get" => {Isent.Webhooks, :get, ["id"], :none},
    "webhooks.update" => {Isent.Webhooks, :update, ["id"], :body},
    "webhooks.delete" => {Isent.Webhooks, :delete, ["id"], :none},
    "webhooks.rotateSecret" => {Isent.Webhooks, :rotate_secret, ["id"], :none},
    "webhooks.test" => {Isent.Webhooks, :test, ["id"], :body},
    "webhooks.deliveries.list" => {Isent.Webhooks.Deliveries, :list, ["id"], :query},
    "webhooks.deliveries.replay" => {Isent.Webhooks.Deliveries, :replay, ["id", "deliveryId"], :none},
    "suppressions.list" => {Isent.Suppressions, :list, [], :query},
    "suppressions.create" => {Isent.Suppressions, :create, [], :body},
    "suppressions.delete" => {Isent.Suppressions, :delete, ["email"], :none}
  }

  @api_errors Map.new(Isent.Error.api_names(), &{&1, true})

  for scenario <- @scenarios do
    @scenario scenario
    test scenario["name"], do: run(@scenario)
  end

  defp run(%{"paginate" => %{"pages" => pages}} = scenario) do
    client = recording_client(scenario)
    {module, _function, path_names, _input} = Map.fetch!(@operations, scenario["operation"])

    items =
      module
      |> apply(:stream, [client | path_args(scenario, path_names)] ++ [scenario["query"] || %{}])
      |> Enum.reduce_while([], fn item, items ->
        if Process.get(:contract_requests) >= pages, do: {:halt, [item | items]}, else: {:cont, [item | items]}
      end)
      |> Enum.reverse()

    exchanges = exchanges()
    assert length(exchanges) == Map.get(scenario["expect"], "attempts", pages)

    exchanges
    |> Enum.with_index()
    |> Enum.each(fn {exchange, index} ->
      assert exchange.status == scenario["expect"]["status"]
      assert exchange.query["limit"] == to_string(scenario["query"]["limit"])

      if index > 0 do
        previous = exchanges |> Enum.take(index) |> Enum.map(& &1.items) |> List.flatten()
        assert exchange.query["after"] == List.last(previous)
      end
    end)

    assert items != []
  end

  # The SDK refuses the call with its own argument error and sends nothing.
  defp run(%{"expect" => %{"rejected" => true}} = scenario) do
    client = recording_client(scenario)
    assert_raise ArgumentError, fn -> call(client, scenario) end
    assert exchanges() == []
  end

  defp run(scenario) do
    expect = scenario["expect"]
    client = recording_client(scenario)
    result = call(client, scenario)
    exchanges = exchanges()
    final = List.last(exchanges)

    assert final, "no request was sent"
    assert final.status == expect["status"]
    assert length(exchanges) == Map.get(expect, "attempts", 1)

    response_headers = check_result(expect, result)

    if expect["request_headers"], do: matches(expect["request_headers"], final.headers)
    if Map.has_key?(expect, "request_body"), do: assert(final.body == expect["request_body"])
    if expect["response_headers"], do: matches(expect["response_headers"], response_headers)

    if length(exchanges) > 1 do
      assert exchanges |> Enum.map(& &1.headers["idempotency-key"]) |> Enum.uniq() |> length() == 1,
             "retries reuse the Idempotency-Key"
    end
  end

  defp check_result(%{"error" => %{} = error}, {:error, %Isent.Error{} = actual}) do
    if error["name"] == "$api_error",
      do: assert(Map.has_key?(@api_errors, actual.name), inspect(actual.name)),
      else: assert(to_string(actual.name) == error["name"])

    if error["status_code"], do: assert(actual.status_code == error["status_code"])
    actual.headers
  end

  defp check_result(%{"error" => nil} = expect, result), do: check_result(Map.delete(expect, "error"), result)

  defp check_result(expect, {:ok, %Isent.Response{data: data, headers: headers}})
       when not is_map_key(expect, "error") do
    for key <- expect["data_keys"] || [], do: assert(has_key?(data, key), "data has no #{key}")
    headers
  end

  defp check_result(_expect, other), do: flunk("unexpected result #{inspect(other)}")

  defp call(client, scenario) do
    {module, function, path_names, input} = Map.fetch!(@operations, scenario["operation"])

    input_args =
      case input do
        :body -> [scenario["body"] || %{}]
        :query -> [scenario["query"] || %{}]
        :none -> []
      end

    options = scenario["options"] || %{}
    opts = [with_response: true, headers: Map.to_list(options["headers"] || %{})]
    opts = if key = options["idempotency_key"], do: [{:idempotency_key, key} | opts], else: opts

    apply(module, function, [client | path_args(scenario, path_names)] ++ input_args ++ [opts])
  end

  defp path_args(scenario, names), do: Enum.map(names, &Map.fetch!(scenario["path"], &1))

  # A Req adapter that records every exchange: Req runs it in the calling (test) process, so it messages itself
  # `{:exchange, map}` and counts requests in the process dictionary.
  defmodule Recorder do
    @moduledoc false

    def run(request) do
      {request, response} = Req.Finch.run(request)
      Process.put(:contract_requests, Process.get(:contract_requests, 0) + 1)
      send(self(), {:exchange, Isent.ContractScenariosTest.exchange(request, response)})
      {request, response}
    end
  end

  defp recording_client(scenario) do
    url = System.get_env("ISENT_CONTRACT_URL") || flunk("Set ISENT_CONTRACT_URL to the Prism mock's URL.")
    Process.put(:contract_requests, 0)

    Isent.client(
      api_key: "is_test_contract",
      base_url: url,
      max_retries: get_in(scenario, ["options", "max_retries"]) || 0,
      req_options: [adapter: Recorder],
      sleep: fn _ms -> :ok end
    )
  end

  @doc false
  def exchange(request, response) do
    body = request.body && request.body |> IO.iodata_to_binary() |> Jason.decode!()

    status =
      case response do
        %Req.Response{status: status} -> status
        _error -> nil
      end

    %{
      headers:
        Map.new(request.headers, fn {name, values} -> {String.downcase(name), Enum.join(List.wrap(values), ", ")} end),
      query: URI.decode_query(request.url.query || ""),
      body: body,
      status: status,
      items: page_ids(response)
    }
  end

  defp page_ids(%Req.Response{body: body}) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, %{"data" => items}} when is_list(items) -> Enum.map(items, & &1["id"])
      _ -> []
    end
  end

  defp page_ids(_response), do: []

  defp exchanges(acc \\ []) do
    receive do
      {:exchange, exchange} -> exchanges([exchange | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp has_key?(data, key), do: Map.has_key?(data, key) or Map.has_key?(data, String.to_atom(key))

  defp matches(expected, actual) do
    for {name, value} <- expected do
      got = actual[String.downcase(name)]

      case value do
        "$present" -> assert got, "#{name} is missing"
        "$absent" -> refute got, "#{name} is present"
        value -> assert got == value, "#{name}: expected #{inspect(value)}, got #{inspect(got)}"
      end
    end
  end
end
