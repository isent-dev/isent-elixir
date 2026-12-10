defmodule Isent.SecretsTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO
  import ExUnit.CaptureLog
  import Isent.TestHelpers

  require Logger

  @key %{
    "object" => "api_key",
    "id" => "key_1",
    "name" => "CI",
    "token_prefix" => "is_live_ab",
    "permission" => "full_access",
    "domain_id" => nil,
    "last_used_at" => nil,
    "created_at" => "2026-01-01T00:00:00.000Z",
    "expires_at" => nil,
    "parent_key_id" => nil,
    "token" => "is_live_SECRET123",
    "brand_new_field" => "kept"
  }

  @webhook %{
    "object" => "webhook",
    "id" => "wh_1",
    "url" => "https://acme.com/hooks",
    "description" => nil,
    "events" => ["email.bounced"],
    "status" => "enabled",
    "failing_since" => nil,
    "created_at" => "2026-01-01T00:00:00.000Z",
    "signing_secret" => "whsec_TOPSECRET"
  }

  # Every string form a secret could leak through.
  defp shown(value) do
    [
      inspect(value),
      inspect(value, pretty: true, width: 20),
      inspect({:ok, value}),
      inspect(%Isent.Response{data: value, status: 201}),
      capture_io(fn -> IO.puts(inspect(value, label: "created")) end),
      capture_log(fn -> Logger.error("created #{inspect(value)}") end)
    ]
  end

  test "apiKeys.create returns an Isent.ApiKeyCreated: the token is readable but never shown" do
    respond(201, @key)
    assert {:ok, %Isent.ApiKeyCreated{token: "is_live_SECRET123"} = key} = Isent.ApiKeys.create(client(), %{name: "CI"})

    assert key.token == "is_live_SECRET123"
    assert key[:token] == "is_live_SECRET123"
    assert Map.get(key, :token) == "is_live_SECRET123"
    assert %{token: "is_live_SECRET123", id: "key_1"} = key
    assert key["brand_new_field"] == "kept"
    assert key.extra == %{"brand_new_field" => "kept"}
    assert Jason.decode!(Jason.encode!(key)) == @key

    for text <- shown(key) do
      refute text =~ "SECRET123"
      assert text =~ "[redacted]"
      assert text =~ "key_1"
    end

    assert inspect(key) =~ ~s(#Isent.ApiKeyCreated<object: "api_key", id: "key_1")
    assert inspect(key) =~ ~s(token: "[redacted]", "brand_new_field" => "kept">)
  end

  test "webhooks.create and rotate_secret return an Isent.WebhookWithSecret: the secret is readable but never shown" do
    respond(201, @webhook)
    assert {:ok, created} = Isent.Webhooks.create(client(), %{url: "https://acme.com/hooks", events: ["email.bounced"]})

    assert {:ok, %Isent.Response{data: rotated} = response} =
             Isent.Webhooks.rotate_secret(client(), "wh_1", with_response: true)

    assert Isent.Webhooks.rotate_secret!(client(), "wh_1").signing_secret == "whsec_TOPSECRET"

    for hook <- [created, rotated] do
      assert %Isent.WebhookWithSecret{signing_secret: "whsec_TOPSECRET", events: ["email.bounced"]} = hook
      assert hook[:signing_secret] == "whsec_TOPSECRET"
      assert Jason.decode!(Jason.encode!(hook)) == @webhook

      for text <- shown(hook) do
        refute text =~ "TOPSECRET"
        assert text =~ "[redacted]"
        assert text =~ "https://acme.com/hooks"
      end
    end

    refute inspect(response) =~ "TOPSECRET"
  end

  # Elixir's own JSON (1.18 and later).
  if Code.ensure_loaded?(JSON) do
    test "Elixir's JSON encodes the real values" do
      json = JSON
      key = Isent.ApiKeyCreated.from_data(%{token: "is_live_SECRET123", id: "key_1"})
      assert %{"token" => "is_live_SECRET123", "id" => "key_1"} = json.decode!(json.encode!(key))
    end
  end

  test "a nil secret shows as nil" do
    assert inspect(Isent.ApiKeyCreated.from_data(%{id: "key_1"})) =~ "token: nil"
  end

  test "Access: update and pop keep the struct whole" do
    key = Isent.ApiKeyCreated.from_data(%{id: "key_1", token: "t"})

    assert {"t", %Isent.ApiKeyCreated{token: nil}} = Access.pop(key, :token)
    assert {nil, %Isent.ApiKeyCreated{}} = Access.pop(key, "unknown")
    assert put_in(key[:name], "renamed").name == "renamed"
    assert put_in(key["later"], 1).extra == %{"later" => 1}
    assert {1, %Isent.ApiKeyCreated{extra: %{}}} = Access.pop(put_in(key["later"], 1), "later")
    assert {"t", %Isent.ApiKeyCreated{token: nil}} = Access.get_and_update(key, :token, fn _ -> :pop end)
    assert {"key_1", %Isent.ApiKeyCreated{id: "key_2"}} = Access.get_and_update(key, :id, &{&1, "key_2"})
  end

  test "other responses stay plain maps" do
    respond(200, %{"object" => "webhook", "id" => "wh_1"})
    assert {:ok, %{id: "wh_1"} = hook} = Isent.Webhooks.get(client(), "wh_1")
    refute is_struct(hook)
  end
end
