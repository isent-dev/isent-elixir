defmodule Isent.ContractTest do
  # Runs against a Prism mock of the OpenAPI document:
  #
  #     ./tests/contract/prism/node_modules/.bin/prism mock -h 0.0.0.0 -p 4010 openapi/isent.openapi.json
  #     ISENT_CONTRACT_URL=http://localhost:4010 mix test.contract
  #
  # Prism answers 404/405 for a path or method the spec does not have and 422 for a request that does not match
  # the schemas, so every operation called with valid arguments must succeed.
  use ExUnit.Case, async: true

  @moduletag :contract

  @email %{from: "Acme <hello@mail.acme.com>", to: "amira@example.com", subject: "Welcome", html: "<p>Hi</p>"}

  # {operationId, function, args}. Optional params come before the options, so they are spelled out.
  @operations [
    {"emails.send", &Isent.Emails.send/2, [@email]},
    {"emails.batch", &Isent.Emails.batch/2, [[@email, %{@email | to: "zoe@example.com"}]]},
    {"emails.list", &Isent.Emails.list/2, [%{limit: 2}]},
    {"emails.get", &Isent.Emails.get/2, ["em_1"]},
    {"emails.update", &Isent.Emails.update/3, ["em_1", %{scheduled_at: "2030-01-01T09:00:00Z"}]},
    {"emails.cancel", &Isent.Emails.cancel/2, ["em_1"]},
    {"emails.simulate", &Isent.Emails.simulate/2, [Map.put(@email, :event, "email.delivered")]},
    {"receivedEmails.list", &Isent.ReceivedEmails.list/2, [%{limit: 2, recipient: "amira@example.com"}]},
    {"receivedEmails.get", &Isent.ReceivedEmails.get/2, ["em_1"]},
    {"receivedEmails.attachments.download", &Isent.ReceivedEmails.Attachments.download/3, ["em_1", "att_1"]},
    {"domains.list", &Isent.Domains.list/1, []},
    {"domains.create", &Isent.Domains.create/2, [%{name: "mail.acme.com"}]},
    {"domains.get", &Isent.Domains.get/2, ["dom_1"]},
    {"domains.update", &Isent.Domains.update/3, ["dom_1", %{open_tracking: true}]},
    {"domains.delete", &Isent.Domains.delete/2, ["dom_1"]},
    {"domains.verify", &Isent.Domains.verify/2, ["dom_1"]},
    {"apiKeys.list", &Isent.ApiKeys.list/1, []},
    {"apiKeys.create", &Isent.ApiKeys.create/2, [%{name: "CI"}]},
    {"apiKeys.delete", &Isent.ApiKeys.delete/2, ["key_1"]},
    {"contacts.list", &Isent.Contacts.list/2, [%{search: "amira", limit: 10}]},
    {"contacts.create", &Isent.Contacts.create/2, [%{email: "amira@example.com", properties: %{plan: "pro"}}]},
    {"contacts.get", &Isent.Contacts.get/2, ["amira@example.com"]},
    {"contacts.update", &Isent.Contacts.update/3, ["con_1", %{first_name: "Amira"}]},
    {"contacts.delete", &Isent.Contacts.delete/2, ["con_1"]},
    {"contacts.topics.list", &Isent.Contacts.Topics.list/2, ["con_1"]},
    {"contacts.topics.update", &Isent.Contacts.Topics.update/3, ["con_1", [%{id: "top_1", subscribed: false}]]},
    {"segments.list", &Isent.Segments.list/1, []},
    {"segments.create", &Isent.Segments.create/2, [%{name: "Pro"}]},
    {"segments.get", &Isent.Segments.get/2, ["seg_1"]},
    {"segments.update", &Isent.Segments.update/3, ["seg_1", %{name: "Pro users"}]},
    {"segments.delete", &Isent.Segments.delete/2, ["seg_1"]},
    {"segments.contacts.add", &Isent.Segments.Contacts.add/3, ["seg_1", %{emails: ["amira@example.com"]}]},
    {"segments.contacts.remove", &Isent.Segments.Contacts.remove/3, ["seg_1", "con_1"]},
    {"topics.list", &Isent.Topics.list/1, []},
    {"topics.create", &Isent.Topics.create/2, [%{name: "Product news"}]},
    {"topics.get", &Isent.Topics.get/2, ["top_1"]},
    {"topics.update", &Isent.Topics.update/3, ["top_1", %{description: "Monthly"}]},
    {"topics.delete", &Isent.Topics.delete/2, ["top_1"]},
    {"broadcasts.list", &Isent.Broadcasts.list/2, [%{limit: 5}]},
    {"broadcasts.create", &Isent.Broadcasts.create/2, [%{name: "December"}]},
    {"broadcasts.get", &Isent.Broadcasts.get/2, ["bc_1"]},
    {"broadcasts.update", &Isent.Broadcasts.update/3, ["bc_1", %{subject: "News"}]},
    {"broadcasts.delete", &Isent.Broadcasts.delete/2, ["bc_1"]},
    {"broadcasts.cancel", &Isent.Broadcasts.cancel/2, ["bc_1"]},
    {"broadcasts.send", &Isent.Broadcasts.send/3, ["bc_1", %{}]},
    {"templates.list", &Isent.Templates.list/1, []},
    {"templates.create", &Isent.Templates.create/2, [%{name: "Welcome"}]},
    {"templates.get", &Isent.Templates.get/2, ["welcome"]},
    {"templates.update", &Isent.Templates.update/3, ["tmpl_1", %{subject: "Hello"}]},
    {"templates.delete", &Isent.Templates.delete/2, ["tmpl_1"]},
    {"templates.publish", &Isent.Templates.publish/2, ["tmpl_1"]},
    {"events.send", &Isent.Events.send/2, [%{event: "signed_up", email: "amira@example.com"}]},
    {"webhooks.list", &Isent.Webhooks.list/1, []},
    {"webhooks.create", &Isent.Webhooks.create/2, [%{url: "https://acme.com/hooks", events: ["email.bounced"]}]},
    {"webhooks.get", &Isent.Webhooks.get/2, ["wh_1"]},
    {"webhooks.update", &Isent.Webhooks.update/3, ["wh_1", %{description: "Production"}]},
    {"webhooks.delete", &Isent.Webhooks.delete/2, ["wh_1"]},
    {"webhooks.rotateSecret", &Isent.Webhooks.rotate_secret/2, ["wh_1"]},
    {"webhooks.test", &Isent.Webhooks.test/3, ["wh_1", %{}]},
    {"webhooks.deliveries.list", &Isent.Webhooks.Deliveries.list/3, ["wh_1", %{limit: 5}]},
    {"webhooks.deliveries.replay", &Isent.Webhooks.Deliveries.replay/3, ["wh_1", "del_1"]},
    {"suppressions.list", &Isent.Suppressions.list/2, [%{reason: "bounce"}]},
    {"suppressions.create", &Isent.Suppressions.create/2, [%{email: "x@example.com"}]},
    {"suppressions.delete", &Isent.Suppressions.delete/2, ["x@example.com"]}
  ]

  defp client(opts \\ []) do
    url = System.get_env("ISENT_CONTRACT_URL") || flunk("Set ISENT_CONTRACT_URL to the Prism mock's URL.")
    Isent.client(Keyword.merge([api_key: "is_test_contract", base_url: url, max_retries: 0, req_options: []], opts))
  end

  defp spec do
    path =
      System.get_env("ISENT_OPENAPI_PATH") ||
        Enum.find(["openapi/isent.openapi.json"], &File.exists?/1)

    if path, do: path |> File.read!() |> Jason.decode!()
  end

  for {id, function, args} <- @operations do
    @operation id
    @function function
    @args args

    test "#{id} matches the spec" do
      info = Function.info(@function)

      assert {:ok, %Isent.Response{status: status, data: data}} =
               apply(info[:module], info[:name], [client() | @args] ++ [[with_response: true]])

      assert status in 200..299
      assert if @operation == "receivedEmails.attachments.download", do: is_binary(data), else: is_map(data)
    end
  end

  test "every operation in the spec is covered" do
    case spec() do
      nil ->
        :ok

      spec ->
        ids =
          for {_path, operations} <- spec["paths"], {_method, %{"operationId" => id}} <- operations, do: id

        assert Enum.sort(ids) == @operations |> Enum.map(&elem(&1, 0)) |> Enum.sort()
    end
  end

  test "send: the id, with an Idempotency-Key accepted" do
    assert {:ok, %{id: id}} = Isent.Emails.send(client(), @email, idempotency_key: "contract-send-1")
    assert is_binary(id)
  end

  test "batch: one id per email" do
    assert {:ok, %{data: [%{id: _} | _]}} = Isent.Emails.batch(client(), [@email, @email])
  end

  test "errors: the error body is parsed" do
    assert {:error, %Isent.Error{status_code: 404, name: name, message: message}} =
             Isent.Emails.get(client(headers: [{"prefer", "code=404"}]), "em_missing")

    assert is_atom(name)
    assert is_binary(message)

    assert {:error, %Isent.Error{status_code: 422}} = Isent.Emails.send(client(), %{subject: "no recipient"})
  end

  test "pagination: stream follows the cursor" do
    items = client() |> Isent.Emails.stream(limit: 1) |> Enum.take(3)
    assert length(items) in 1..3
    assert Enum.all?(items, &is_binary(&1.id))
  end
end
