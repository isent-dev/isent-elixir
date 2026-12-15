defmodule Isent.OperationsTest do
  # Every operation in the spec: the method, path and body (or query) it sends, with an explicit client, with the
  # default client, and through the bang variant.
  use ExUnit.Case, async: true

  import Isent.TestHelpers

  @email %{from: "Acme <hello@mail.acme.com>", to: "amira@example.com", subject: "Hi", text: "Hello"}

  # {operationId, module, function, args, method, path, body or query}
  @operations [
    {"emails.send", Isent.Emails, :send, [@email], "POST", "/v1/emails",
     {:body,
      %{"from" => "Acme <hello@mail.acme.com>", "to" => ["amira@example.com"], "subject" => "Hi", "text" => "Hello"}}},
    {"emails.batch", Isent.Emails, :batch, [[@email, %{@email | to: "zoe@example.com"}]], "POST", "/v1/emails/batch",
     {:body,
      [
        %{"from" => "Acme <hello@mail.acme.com>", "to" => ["amira@example.com"], "subject" => "Hi", "text" => "Hello"},
        %{"from" => "Acme <hello@mail.acme.com>", "to" => ["zoe@example.com"], "subject" => "Hi", "text" => "Hello"}
      ]}},
    {"emails.list", Isent.Emails, :list, [%{limit: 10, after: "em_1"}], "GET", "/v1/emails",
     {:query, %{"limit" => "10", "after" => "em_1"}}},
    {"emails.get", Isent.Emails, :get, ["em_1"], "GET", "/v1/emails/em_1", nil},
    {"emails.update", Isent.Emails, :update, ["em_1", %{scheduled_at: "in 1 hour"}], "PATCH", "/v1/emails/em_1",
     {:body, %{"scheduled_at" => "in 1 hour"}}},
    {"emails.cancel", Isent.Emails, :cancel, ["em_1"], "POST", "/v1/emails/em_1/cancel", nil},
    {"emails.simulate", Isent.Emails, :simulate, [Map.put(@email, :event, "email.delivered")], "POST",
     "/v1/sandbox/emails",
     {:body,
      %{
        "from" => "Acme <hello@mail.acme.com>",
        "to" => "amira@example.com",
        "subject" => "Hi",
        "text" => "Hello",
        "event" => "email.delivered"
      }}},
    {"receivedEmails.list", Isent.ReceivedEmails, :list,
     [[limit: 2, after: "em_1", recipient: "a+b@example.com", query: "Q1 & Q2", domain_id: "dom_1"]], "GET",
     "/v1/received-emails",
     {:query,
      %{
        "limit" => "2",
        "after" => "em_1",
        "recipient" => "a+b@example.com",
        "query" => "Q1 & Q2",
        "domain_id" => "dom_1"
      }}},
    {"receivedEmails.get", Isent.ReceivedEmails, :get, ["em/1"], "GET", "/v1/received-emails/em%2F1", nil},
    {"receivedEmails.attachments.download", Isent.ReceivedEmails.Attachments, :download, ["em/1", "att 1?#"], "GET",
     "/v1/received-emails/em%2F1/attachments/att%201%3F%23", nil},
    {"domains.list", Isent.Domains, :list, [], "GET", "/v1/domains", nil},
    {"domains.create", Isent.Domains, :create, [%{name: "mail.acme.com", region: "eu-west-1", tls: "opportunistic"}],
     "POST", "/v1/domains", {:body, %{"name" => "mail.acme.com", "region" => "eu-west-1", "tls" => "opportunistic"}}},
    {"domains.get", Isent.Domains, :get, ["dom_1"], "GET", "/v1/domains/dom_1", nil},
    {"domains.update", Isent.Domains, :update, ["dom_1", %{open_tracking: true, tracking_subdomain: nil}], "PATCH",
     "/v1/domains/dom_1", {:body, %{"open_tracking" => true, "tracking_subdomain" => nil}}},
    {"domains.delete", Isent.Domains, :delete, ["dom_1"], "DELETE", "/v1/domains/dom_1", nil},
    {"domains.verify", Isent.Domains, :verify, ["dom_1"], "POST", "/v1/domains/dom_1/verify", nil},
    {"apiKeys.list", Isent.ApiKeys, :list, [], "GET", "/v1/api-keys", nil},
    {"apiKeys.create", Isent.ApiKeys, :create, [%{name: "CI", permission: "sending_access"}], "POST", "/v1/api-keys",
     {:body, %{"name" => "CI", "permission" => "sending_access"}}},
    {"apiKeys.delete", Isent.ApiKeys, :delete, ["key_1"], "DELETE", "/v1/api-keys/key_1", nil},
    {"contacts.list", Isent.Contacts, :list, [[search: "amira", segment_id: "seg_1"]], "GET", "/v1/contacts",
     {:query, %{"search" => "amira", "segment_id" => "seg_1"}}},
    {"contacts.create", Isent.Contacts, :create, [%{email: "amira@example.com", properties: %{plan: "pro"}}], "POST",
     "/v1/contacts", {:body, %{"email" => "amira@example.com", "properties" => %{"plan" => "pro"}}}},
    {"contacts.get", Isent.Contacts, :get, ["amira@example.com"], "GET", "/v1/contacts/amira@example.com", nil},
    {"contacts.update", Isent.Contacts, :update, ["con_1", %{first_name: "Amira"}], "PATCH", "/v1/contacts/con_1",
     {:body, %{"first_name" => "Amira"}}},
    {"contacts.delete", Isent.Contacts, :delete, ["con_1"], "DELETE", "/v1/contacts/con_1", nil},
    {"contacts.topics.list", Isent.Contacts.Topics, :list, ["con_1"], "GET", "/v1/contacts/con_1/topics", nil},
    {"contacts.topics.update", Isent.Contacts.Topics, :update, ["con_1", [%{id: "top_1", subscribed: false}]], "PATCH",
     "/v1/contacts/con_1/topics", {:body, [%{"id" => "top_1", "subscribed" => false}]}},
    {"segments.list", Isent.Segments, :list, [], "GET", "/v1/segments", nil},
    {"segments.create", Isent.Segments, :create, [%{name: "Pro", filter: %{"plan" => "pro"}}], "POST", "/v1/segments",
     {:body, %{"name" => "Pro", "filter" => %{"plan" => "pro"}}}},
    {"segments.get", Isent.Segments, :get, ["seg_1"], "GET", "/v1/segments/seg_1", nil},
    {"segments.update", Isent.Segments, :update, ["seg_1", %{name: "Pro users"}], "PATCH", "/v1/segments/seg_1",
     {:body, %{"name" => "Pro users"}}},
    {"segments.delete", Isent.Segments, :delete, ["seg_1"], "DELETE", "/v1/segments/seg_1", nil},
    {"segments.contacts.add", Isent.Segments.Contacts, :add, ["seg_1", %{contact_ids: ["con_1"]}], "POST",
     "/v1/segments/seg_1/contacts", {:body, %{"contact_ids" => ["con_1"]}}},
    {"segments.contacts.remove", Isent.Segments.Contacts, :remove, ["seg_1", "con_1"], "DELETE",
     "/v1/segments/seg_1/contacts/con_1", nil},
    {"topics.list", Isent.Topics, :list, [], "GET", "/v1/topics", nil},
    {"topics.create", Isent.Topics, :create, [%{name: "Product news", default_subscription: "opt_in"}], "POST",
     "/v1/topics", {:body, %{"name" => "Product news", "default_subscription" => "opt_in"}}},
    {"topics.get", Isent.Topics, :get, ["top_1"], "GET", "/v1/topics/top_1", nil},
    {"topics.update", Isent.Topics, :update, ["top_1", %{description: "Monthly"}], "PATCH", "/v1/topics/top_1",
     {:body, %{"description" => "Monthly"}}},
    {"topics.delete", Isent.Topics, :delete, ["top_1"], "DELETE", "/v1/topics/top_1", nil},
    {"broadcasts.list", Isent.Broadcasts, :list, [], "GET", "/v1/broadcasts", {:query, %{}}},
    {"broadcasts.create", Isent.Broadcasts, :create, [%{name: "December", segment_id: "seg_1"}], "POST",
     "/v1/broadcasts", {:body, %{"name" => "December", "segment_id" => "seg_1"}}},
    {"broadcasts.get", Isent.Broadcasts, :get, ["bc_1"], "GET", "/v1/broadcasts/bc_1", nil},
    {"broadcasts.update", Isent.Broadcasts, :update, ["bc_1", %{subject: "News", from: nil}], "PATCH",
     "/v1/broadcasts/bc_1", {:body, %{"subject" => "News", "from" => nil}}},
    {"broadcasts.delete", Isent.Broadcasts, :delete, ["bc_1"], "DELETE", "/v1/broadcasts/bc_1", nil},
    {"broadcasts.cancel", Isent.Broadcasts, :cancel, ["bc_1"], "POST", "/v1/broadcasts/bc_1/cancel", nil},
    {"broadcasts.send", Isent.Broadcasts, :send, ["bc_1", %{scheduled_at: "tomorrow at 9am"}], "POST",
     "/v1/broadcasts/bc_1/send", {:body, %{"scheduled_at" => "tomorrow at 9am"}}},
    {"templates.list", Isent.Templates, :list, [], "GET", "/v1/templates", nil},
    {"templates.create", Isent.Templates, :create, [%{name: "Welcome", html: "<p>Hi {{name}}</p>"}], "POST",
     "/v1/templates", {:body, %{"name" => "Welcome", "html" => "<p>Hi {{name}}</p>"}}},
    {"templates.get", Isent.Templates, :get, ["welcome"], "GET", "/v1/templates/welcome", nil},
    {"templates.update", Isent.Templates, :update, ["tmpl_1", %{subject: "Hello", preview_text: nil}], "PATCH",
     "/v1/templates/tmpl_1", {:body, %{"subject" => "Hello", "preview_text" => nil}}},
    {"templates.delete", Isent.Templates, :delete, ["tmpl_1"], "DELETE", "/v1/templates/tmpl_1", nil},
    {"templates.publish", Isent.Templates, :publish, ["tmpl_1"], "POST", "/v1/templates/tmpl_1/publish", nil},
    {"events.send", Isent.Events, :send, [%{event: "signed_up", email: "amira@example.com"}], "POST", "/v1/events",
     {:body, %{"event" => "signed_up", "email" => "amira@example.com"}}},
    {"webhooks.list", Isent.Webhooks, :list, [], "GET", "/v1/webhooks", nil},
    {"webhooks.create", Isent.Webhooks, :create, [%{url: "https://acme.com/hooks", events: ["email.bounced"]}], "POST",
     "/v1/webhooks", {:body, %{"url" => "https://acme.com/hooks", "events" => ["email.bounced"]}}},
    {"webhooks.get", Isent.Webhooks, :get, ["wh_1"], "GET", "/v1/webhooks/wh_1", nil},
    {"webhooks.update", Isent.Webhooks, :update, ["wh_1", %{status: "disabled", description: nil}], "PATCH",
     "/v1/webhooks/wh_1", {:body, %{"status" => "disabled", "description" => nil}}},
    {"webhooks.delete", Isent.Webhooks, :delete, ["wh_1"], "DELETE", "/v1/webhooks/wh_1", nil},
    {"webhooks.rotateSecret", Isent.Webhooks, :rotate_secret, ["wh_1"], "POST", "/v1/webhooks/wh_1/rotate-secret", nil},
    {"webhooks.test", Isent.Webhooks, :test, ["wh_1", %{event: "email.sent"}], "POST", "/v1/webhooks/wh_1/test",
     {:body, %{"event" => "email.sent"}}},
    {"webhooks.deliveries.list", Isent.Webhooks.Deliveries, :list, ["wh_1", %{limit: 5}], "GET",
     "/v1/webhooks/wh_1/deliveries", {:query, %{"limit" => "5"}}},
    {"webhooks.deliveries.replay", Isent.Webhooks.Deliveries, :replay, ["wh_1", "del_1"], "POST",
     "/v1/webhooks/wh_1/deliveries/del_1/replay", nil},
    {"suppressions.list", Isent.Suppressions, :list, [%{reason: :bounce, search: nil}], "GET", "/v1/suppressions",
     {:query, %{"reason" => "bounce"}}},
    {"suppressions.create", Isent.Suppressions, :create, [%{email: "x@example.com", detail: "asked"}], "POST",
     "/v1/suppressions", {:body, %{"email" => "x@example.com", "detail" => "asked"}}},
    {"suppressions.delete", Isent.Suppressions, :delete, ["x+tag@example.com"], "DELETE",
     "/v1/suppressions/x+tag@example.com", nil}
  ]

  test "covers every operation of the spec exactly once" do
    paths = "openapi/isent.openapi.json" |> File.read!() |> Jason.decode!() |> Map.fetch!("paths")
    ids = for {_path, methods} <- paths, {_method, %{"operationId" => id}} <- methods, do: id
    assert Enum.sort(ids) == @operations |> Enum.map(&elem(&1, 0)) |> Enum.sort()
  end

  for {id, module, function, args, method, path, expected} <- @operations do
    @module module
    @function function
    @args args
    @method method
    @path path
    @expected expected

    describe id do
      test "sends #{method} #{path} with an explicit client" do
        respond_success(@module)

        assert {:ok, data} = apply(@module, @function, [client() | @args])
        assert_success(@module, data)
        assert_request(request!(), @method, @path, @expected)
      end

      test "works with the default client and per-request options" do
        respond_success(@module)

        assert {:ok, %Isent.Response{data: data, status: 200}} =
                 apply(@module, @function, @args ++ default_args(@module, @function, @args) ++ [[with_response: true]])

        assert_success(@module, data)
        request = request!()
        assert request.headers["authorization"] == "Bearer is_test_default"
        assert_request(request, @method, @path, @expected)
      end

      test "has a bang variant" do
        respond_success(@module)
        assert_success(@module, apply(@module, :"#{@function}!", [client() | @args]))

        respond(404, %{"statusCode" => 404, "name" => "not_found", "message" => "Not found."})

        assert_raise Isent.Error, ~r/not_found: Not found/, fn ->
          apply(@module, :"#{@function}!", [client() | @args])
        end
      end
    end
  end

  @bytes <<0, 255, 128, 0>>
  defp respond_success(Isent.ReceivedEmails.Attachments),
    do: respond(200, @bytes, [{"content-type", "application/octet-stream"}])

  defp respond_success(_module), do: respond(200, %{"id" => "x_1", "object" => "thing"})

  defp assert_success(Isent.ReceivedEmails.Attachments, data), do: assert(data == @bytes)
  defp assert_success(_module, data), do: assert(%{id: "x_1", object: "thing"} = data)

  # A list whose params are left out needs them spelled out before the options.
  defp default_args(Isent.Broadcasts, :list, []), do: [%{}]
  defp default_args(_module, _function, _args), do: []

  defp assert_request(request, method, path, expected) do
    assert request.method == method
    assert request.path == path

    case expected do
      nil ->
        assert request.body == nil
        assert request.query == %{}

      {:body, body} ->
        assert request.body == body
        assert request.headers["content-type"] == "application/json"

      {:query, query} ->
        assert request.query == query
        assert request.body == nil
    end
  end
end
