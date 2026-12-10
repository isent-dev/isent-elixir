defmodule Isent.DecoderTest do
  use ExUnit.Case, async: true

  import Isent.TestHelpers

  alias Isent.Webhooks.Deliveries

  test "known keys become atoms; unknown keys stay strings" do
    respond(200, %{"id" => "dom_1", "created_at" => "2026-01-01T00:00:00.000Z", "brand_new_field" => %{"id" => "x"}})

    assert {:ok, data} = Isent.Domains.get(client(), "dom_1")
    assert data == %{"brand_new_field" => %{id: "x"}, id: "dom_1", created_at: "2026-01-01T00:00:00.000Z"}
  end

  test "contact properties are never atomized" do
    body = %{
      "object" => "contact",
      "id" => "con_1",
      "email" => "amira@example.com",
      "properties" => %{"plan" => "pro", "id" => "own-id", "nested" => %{"name" => "x"}}
    }

    respond(200, body)

    assert {:ok, contact} = Isent.Contacts.get(client(), "con_1")
    assert contact.properties == %{"plan" => "pro", "id" => "own-id", "nested" => %{"name" => "x"}}
    assert contact.email == "amira@example.com"
  end

  test "email delivery events keep their free-form data string-keyed" do
    respond(200, %{
      "id" => "em_1",
      "tags" => [%{"name" => "category", "value" => "welcome"}],
      "events" => [
        %{"type" => "bounced", "occurred_at" => "2026-01-01T00:00:00Z", "data" => %{"bounceType" => "Permanent"}}
      ]
    })

    assert {:ok, email} = Isent.Emails.get(client(), "em_1")
    assert email.tags == [%{name: "category", value: "welcome"}]
    assert [%{type: "bounced", occurred_at: _, data: %{"bounceType" => "Permanent"}}] = email.events
  end

  test "template variable definitions (a list) are decoded; send variables (a map) are not" do
    respond(200, %{"id" => "tmpl_1", "variables" => [%{"key" => "name", "type" => "string", "fallback" => "there"}]})
    assert {:ok, %{variables: [%{key: "name", type: "string", fallback: "there"}]}} = Isent.Templates.get(client(), "t")
  end

  test "segment filter, delivery payload and headers stay string-keyed" do
    respond(200, %{"data" => [%{"id" => "del_1", "payload" => %{"type" => "email.sent", "data" => %{"to" => []}}}]})

    assert {:ok, %{data: [%{payload: %{"type" => "email.sent", "data" => %{"to" => []}}}]}} =
             Deliveries.list(client(), "wh_1")

    respond(200, %{"id" => "seg_1", "filter" => %{"name" => "x"}})
    assert {:ok, %{filter: %{"name" => "x"}}} = Isent.Segments.get(client(), "seg_1")
  end

  test "API keys carry expires_at and parent_key_id; templates preview_text, editor and required variables" do
    respond(200, %{
      "data" => [%{"id" => "key_1", "expires_at" => "2027-01-01T00:00:00.000Z", "parent_key_id" => "key_0"}]
    })

    assert {:ok, %{data: [%{expires_at: "2027-01-01T00:00:00.000Z", parent_key_id: "key_0"}]}} =
             Isent.ApiKeys.list(client())

    respond(201, %{"id" => "key_2", "token" => "is_live_x", "expires_at" => nil, "parent_key_id" => nil})

    assert {:ok, %Isent.ApiKeyCreated{expires_at: nil, parent_key_id: nil}} =
             Isent.ApiKeys.create(client(), %{name: "CI"})

    respond(200, %{
      "id" => "tmpl_1",
      "preview_text" => "Thanks for your order",
      "editor" => "html",
      "variables" => [%{"key" => "order_url", "type" => "url", "required" => true}]
    })

    assert {:ok, %{preview_text: "Thanks for your order", editor: "html", variables: [%{type: "url", required: true}]}} =
             Isent.Templates.get(client(), "tmpl_1")
  end

  test "the known keys are unique" do
    keys = Isent.Decoder.known_keys()
    assert keys == Enum.uniq(keys)
  end
end
