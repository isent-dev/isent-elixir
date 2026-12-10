defmodule Isent.WebhooksTest do
  use ExUnit.Case, async: true

  # The shared Standard Webhooks vectors, read from the repo checkout (tests/contract/webhook-vectors.json).
  @vectors_path "tests/contract/webhook-vectors.json"
  @external_resource @vectors_path
  @vectors @vectors_path |> File.read!() |> Jason.decode!()
  @secret @vectors["secret"]

  for vector <- @vectors["cases"] do
    @vector vector

    test "vector: #{vector["name"]}" do
      %{"payload" => payload, "headers" => headers, "now" => now, "expect" => expect} = @vector
      secret = Map.get(@vector, "secret", @secret)
      result = Isent.Webhooks.verify(payload, headers, secret, now: now, tolerance: @vectors["tolerance"])

      case expect do
        "valid" ->
          assert {:ok, %{type: type, created_at: _, data: data}} = result
          assert type == Jason.decode!(payload)["type"]
          assert is_map(data)

        reason ->
          assert result == {:error, String.to_existing_atom(reason)}
      end
    end
  end

  describe "verify/4" do
    setup do
      [valid] = Enum.filter(@vectors["cases"], &(&1["name"] == "valid"))
      %{valid: valid}
    end

    test "returns the decoded event", %{valid: valid} do
      assert {:ok, event} = Isent.Webhooks.verify(valid["payload"], valid["headers"], @secret, now: valid["now"])

      assert %{
               type: "email.delivered",
               created_at: "2025-12-03T00:00:00.000Z",
               data: %{email_id: "em_01JEZ0K7Q8R6V3M2N1P0B9C8D7", tags: [%{name: "category", value: "welcome"}]}
             } = event

      assert event.data.event == %{smtpResponse: "250 2.0.0 OK", recipients: ["amira@example.com"]}
    end

    test "accepts header lists in any case, with list values", %{valid: valid} do
      headers = Enum.map(valid["headers"], fn {name, value} -> {String.upcase(name), [value]} end)
      assert {:ok, _} = Isent.Webhooks.verify(valid["payload"], headers, @secret, now: valid["now"])
    end

    test "a secret without the whsec_ prefix works", %{valid: valid} do
      "whsec_" <> raw = @secret
      assert {:ok, _} = Isent.Webhooks.verify(valid["payload"], valid["headers"], raw, now: valid["now"])
    end

    test "a bad secret is invalid_secret", %{valid: valid} do
      for secret <- ["whsec_not base64!", "whsec_", ""] do
        assert {:error, :invalid_secret} =
                 Isent.Webhooks.verify(valid["payload"], valid["headers"], secret, now: valid["now"])
      end
    end

    test "a timestamp that is not Unix seconds is invalid_timestamp", %{valid: valid} do
      headers = Map.put(valid["headers"], "webhook-timestamp", "2025-12-03T00:00:00Z")
      assert {:error, :invalid_timestamp} = Isent.Webhooks.verify(valid["payload"], headers, @secret, now: 0)
    end

    test "the tolerance is configurable", %{valid: valid} do
      assert {:error, :timestamp_too_old} =
               Isent.Webhooks.verify(valid["payload"], valid["headers"], @secret, now: valid["now"], tolerance: 5)
    end

    test "uses the system clock by default", %{valid: valid} do
      assert {:error, :timestamp_too_old} = Isent.Webhooks.verify(valid["payload"], valid["headers"], @secret)
    end

    test "a signed body that is not an event is invalid_payload" do
      for payload <- ["not json", ~s({"data":{}}), ~s([1])] do
        signature = Isent.Webhooks.sign("msg_1", 1_000, payload, @secret)
        headers = %{"webhook-id" => "msg_1", "webhook-timestamp" => "1000", "webhook-signature" => signature}
        assert {:error, :invalid_payload} = Isent.Webhooks.verify(payload, headers, @secret, now: 1_000)
      end
    end

    test "malformed signature entries are skipped" do
      payload = ~s({"type":"email.sent","created_at":"x","data":{}})
      good = Isent.Webhooks.sign("msg_1", 1_000, payload, @secret)
      noise = "v1 v1, v1,!!! v2,abc v1,AAAA #{good}"
      headers = %{"webhook-id" => "msg_1", "webhook-timestamp" => "1000", "webhook-signature" => noise}

      assert {:ok, %{type: "email.sent"}} = Isent.Webhooks.verify(payload, headers, @secret, now: 1_000)
    end

    test "repeated and comma-coalesced headers reject duplicate id/timestamp while preserving signature rotation" do
      payload = ~s({"type":"email.sent","created_at":"x","data":{}})
      good = Isent.Webhooks.sign("msg_1", 1_000, payload, @secret)

      dup_id = [
        {"webhook-id", "msg_1"},
        {"webhook-id", "msg_2"},
        {"webhook-timestamp", "1000"},
        {"webhook-signature", good}
      ]

      assert {:error, :invalid_signature} = Isent.Webhooks.verify(payload, dup_id, @secret, now: 1_000)

      coalesced_id = %{"webhook-id" => "msg_1, msg_2", "webhook-timestamp" => "1000", "webhook-signature" => good}
      assert {:error, :invalid_signature} = Isent.Webhooks.verify(payload, coalesced_id, @secret, now: 1_000)

      dup_ts = [
        {"webhook-id", "msg_1"},
        {"webhook-timestamp", "1000"},
        {"webhook-timestamp", "1000"},
        {"webhook-signature", good}
      ]

      assert {:error, :invalid_timestamp} = Isent.Webhooks.verify(payload, dup_ts, @secret, now: 1_000)

      rotated_tuples = [
        {"webhook-id", "msg_1"},
        {"webhook-timestamp", "1000"},
        {"webhook-signature", "v1,AAAA"},
        {"webhook-signature", good}
      ]

      assert {:ok, %{type: "email.sent"}} = Isent.Webhooks.verify(payload, rotated_tuples, @secret, now: 1_000)

      coalesced_sig = %{
        "webhook-id" => "msg_1",
        "webhook-timestamp" => "1000",
        "webhook-signature" => "v1,AAAA, #{good}"
      }

      assert {:ok, %{type: "email.sent"}} = Isent.Webhooks.verify(payload, coalesced_sig, @secret, now: 1_000)
    end
  end

  describe "sign/4" do
    test "reproduces the vector signature" do
      [valid] = Enum.filter(@vectors["cases"], &(&1["name"] == "valid"))
      %{"webhook-id" => id, "webhook-timestamp" => ts, "webhook-signature" => signature} = valid["headers"]
      assert Isent.Webhooks.sign(id, String.to_integer(ts), valid["payload"], @secret) == signature
    end

    test "raises on a bad secret" do
      assert_raise ArgumentError, fn -> Isent.Webhooks.sign("msg_1", 1, "{}", "whsec_!!") end
    end
  end
end
