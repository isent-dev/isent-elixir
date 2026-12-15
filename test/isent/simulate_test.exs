defmodule Isent.SimulateTest do
  use ExUnit.Case, async: true

  import Isent.TestHelpers

  test "empty variable values are an object, while a template defines variables as a list" do
    respond()
    params = [from: "hello@mail.acme.com", to: "a@example.com", subject: "Hi", text: "Hello", event: "email.bounced"]
    assert {:ok, _} = Isent.Emails.simulate(client(), params ++ [variables: []])
    assert request!().body["variables"] == %{}

    assert {:ok, _} = Isent.Templates.create(client(), name: "Hi", subject: "Hi", text: "Hello", variables: [])
    assert request!().body["variables"] == []
  end

  test "simulates without sending and preserves the event data keys" do
    respond(200, %{
      id: "em_1",
      preview: %{subject: "Hi Amira", text: "Hello", html: nil},
      event: %{type: "email.received", created_at: "2026-12-14T09:00:00Z", data: %{"id" => "em_1"}}
    })

    params = %{
      from: "hello@mail.acme.com",
      to: ["amira@example.com"],
      subject: "Hi {{name}}",
      text: "Hello",
      event: "email.received",
      variables: %{"name" => "Amira"}
    }

    assert {:ok, %{preview: preview, event: event}} = Isent.Emails.simulate(client(), params)
    assert preview == %{subject: "Hi Amira", text: "Hello", html: nil}
    assert event.type == "email.received"
    assert event.data == %{"id" => "em_1"}
    request = request!()
    assert request.path == "/v1/sandbox/emails"
    assert request.body == params |> Jason.encode!() |> Jason.decode!()
    refute Map.has_key?(request.headers, "idempotency-key")
  end
end
