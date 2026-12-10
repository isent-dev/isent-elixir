defmodule Swoosh.Adapters.IsentTest do
  use ExUnit.Case, async: true

  import Isent.TestHelpers
  import Swoosh.Email

  alias Swoosh.Adapters.Isent, as: Adapter

  @config [
    api_key: "is_test_swoosh",
    base_url: "https://api.isent.test/v1",
    req_options: [plug: {Req.Test, Isent.Stub}]
  ]

  defmodule Mailer do
    use Swoosh.Mailer, otp_app: :isent, adapter: Swoosh.Adapters.Isent
  end

  defp email do
    new()
    |> from({"Acme", "hello@mail.acme.com"})
    |> to([{"Amira", "amira@example.com"}, "zoe@example.com"])
    |> cc({"", "cc@example.com"})
    |> bcc({nil, "bcc@example.com"})
    |> reply_to({"Support, Acme", "support@acme.com"})
    |> subject("Welcome")
    |> html_body("<p>Hi</p>")
    |> text_body("Hi")
    |> header("X-Campaign", "welcome")
  end

  test "deliver/2 maps every field" do
    respond(200, %{"id" => "em_1"})

    email =
      email()
      |> attachment(Swoosh.Attachment.new({:data, "a,b"}, filename: "data.csv", content_type: "text/csv"))
      |> put_provider_option(:tags, category: "welcome")
      |> put_provider_option(:scheduled_at, "in 1 hour")

    assert {:ok, %{id: "em_1"}} = Adapter.deliver(email, @config)

    request = request!()
    assert request.path == "/v1/emails"
    assert request.headers["authorization"] == "Bearer is_test_swoosh"

    assert request.body == %{
             "from" => "Acme <hello@mail.acme.com>",
             "to" => ["Amira <amira@example.com>", "zoe@example.com"],
             "cc" => ["cc@example.com"],
             "bcc" => ["bcc@example.com"],
             "reply_to" => [~s("Support, Acme" <support@acme.com>)],
             "subject" => "Welcome",
             "html" => "<p>Hi</p>",
             "text" => "Hi",
             "headers" => %{"X-Campaign" => "welcome"},
             "attachments" => [%{"filename" => "data.csv", "content" => "YSxi", "content_type" => "text/csv"}],
             "tags" => [%{"name" => "category", "value" => "welcome"}],
             "scheduled_at" => "in 1 hour"
           }
  end

  test "deliver/2 sends a template and an idempotency key" do
    respond(200, %{"id" => "em_1"})

    email =
      [to: "a@example.com"]
      |> new()
      |> put_provider_option(:template, %{id: "welcome", variables: %{"name" => "Amira"}})
      |> put_provider_option(:idempotency_key, "signup-42")
      |> put_provider_option(:tags, [%{name: "a", value: "b"}])

    assert {:ok, _} = Adapter.deliver(email, @config)

    request = request!()
    assert request.headers["idempotency-key"] == "signup-42"

    assert request.body == %{
             "to" => ["a@example.com"],
             "template" => %{"id" => "welcome", "variables" => %{"name" => "Amira"}},
             "tags" => [%{"name" => "a", "value" => "b"}]
           }
  end

  test "deliver/2 returns the API error" do
    respond(403, %{"statusCode" => 403, "name" => "invalid_from_address", "message" => "Verify your domain."})
    assert {:error, %Isent.Error{name: :invalid_from_address}} = Adapter.deliver(email(), @config)
  end

  test "deliver_many/2 sends one batch" do
    respond(200, %{"data" => [%{"id" => "em_1"}, %{"id" => "em_2"}]})

    assert {:ok, [%{id: "em_1"}, %{id: "em_2"}]} = Adapter.deliver_many([email(), email()], @config)
    assert %{path: "/v1/emails/batch", body: [%{"subject" => "Welcome"}, %{"subject" => "Welcome"}]} = request!()
    assert Adapter.deliver_many([], @config) == {:ok, []}
  end

  test "deliver_many/2 sends the key the emails give, and refuses different ones" do
    respond(200, %{"data" => [%{"id" => "em_1"}, %{"id" => "em_2"}]})
    keyed = put_provider_option(email(), :idempotency_key, "batch-7")

    Adapter.deliver_many([email(), keyed], @config)
    assert request!().headers["idempotency-key"] == "batch-7"

    Adapter.deliver_many([keyed, keyed], @config)
    assert request!().headers["idempotency-key"] == "batch-7"

    assert_raise ArgumentError, ~r/different :idempotency_key/, fn ->
      Adapter.deliver_many([keyed, put_provider_option(email(), :idempotency_key, "batch-8")], @config)
    end

    assert requests() == []
  end

  test "deliver_many/2 refuses attachments and scheduling before sending" do
    respond(200, %{"data" => [%{"id" => "em_1"}, %{"id" => "em_2"}]})
    attached = attachment(email(), Swoosh.Attachment.new({:data, "hi"}, filename: "hi.txt"))
    scheduled = put_provider_option(email(), :scheduled_at, "in 1 hour")

    assert_raise ArgumentError, ~r/email 1: attachments are not supported in a batch/, fn ->
      Adapter.deliver_many([email(), attached], @config)
    end

    assert_raise ArgumentError, ~r/email 0: scheduled_at is not supported in a batch/, fn ->
      Adapter.deliver_many([scheduled, email()], @config)
    end

    assert requests() == []
  end

  test "deliver_many/2 returns the API error" do
    respond(422, %{"statusCode" => 422, "name" => "validation_error", "message" => "Bad."})
    assert {:error, %Isent.Error{name: :validation_error}} = Adapter.deliver_many([email()], @config)
  end

  test "works through a Swoosh mailer" do
    respond(200, %{"id" => "em_9"})
    assert {:ok, %{id: "em_9"}} = Mailer.deliver(email(), @config)
  end

  test "params/1 strips reserved headers and keeps custom headers" do
    email =
      new()
      |> from("hello@mail.acme.com")
      |> to("amira@example.com")
      |> subject("Hi")
      |> text_body("Hi")
      |> header("Message-ID", "<msg-1@mail.acme.com>")
      |> header("DKIM-Signature", "v=1; a=rsa-sha256")
      |> header("Resent-From", "other@mail.acme.com")
      |> header("X-SES-Configuration-Set", "default")
      |> header("X-Entity-Ref-ID", "42")

    assert Adapter.params(email).headers == %{"X-Entity-Ref-ID" => "42"}

    only_reserved =
      new()
      |> from("hello@mail.acme.com")
      |> to("amira@example.com")
      |> text_body("Hi")
      |> header("Date", "Thu, 03 Dec 2026 10:00:00 +0000")
      |> header("X-SES-Message-Tags", "k=v")

    refute Map.has_key?(Adapter.params(only_reserved), :headers)
  end
end
