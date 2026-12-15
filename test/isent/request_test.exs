defmodule Isent.RequestTest do
  use ExUnit.Case, async: true

  import Isent.TestHelpers

  alias Isent.Contacts.Topics
  alias Isent.{Error, Response}
  alias Isent.Webhooks.Deliveries

  @email %{from: "Acme <hello@mail.acme.com>", to: "amira@example.com", subject: "Hi", text: "Hello"}
  @server_error {500, %{"statusCode" => 500, "name" => "internal_server_error", "message" => "Boom."}, []}
  @ok {200, %{"id" => "em_1"}, []}

  describe "requests" do
    test "partial event acceptance exposes the limit and started runs" do
      run = %{"object" => "automation_run", "id" => "run_1", "automation_id" => "au_1", "status" => "running"}

      respond(202, %{
        "object" => "event",
        "event" => "order.paid",
        "contact_id" => "con_1",
        "runs" => [run],
        "limit_reached" => true
      })

      assert {:ok, %{limit_reached: true, runs: [%{id: "run_1"}]}} =
               Isent.Events.send(client(), event: "order.paid", contact_id: "con_1")
    end

    test "send the API key, user agent and JSON headers" do
      respond(200, %{"id" => "em_1"})
      Isent.Emails.send(client(), @email)

      request = request!()
      assert request.headers["authorization"] == "Bearer is_test_123"
      assert request.headers["user-agent"] == "isent-elixir/#{Isent.version()}"
      assert request.headers["accept"] == "application/json"
      assert request.headers["content-type"] == "application/json"
    end

    test "add client and per-request headers" do
      respond()
      Isent.Domains.list(client(headers: [{"X-Team", "acme"}]), headers: %{"X-Trace" => "abc"})

      request = request!()
      assert request.headers["x-team"] == "acme"
      assert request.headers["x-trace"] == "abc"
    end

    test "accept keyword params, nested keyword lists and DateTimes" do
      respond()
      at = ~U[2026-12-24 09:00:00Z]

      Isent.Emails.send(client(), to: "a@example.com", template: [id: "welcome", variables: %{"name" => "Amira"}])
      Isent.Emails.update(client(), "em_1", scheduled_at: at)

      assert [send, update] = requests()

      assert send.body == %{
               "to" => ["a@example.com"],
               "template" => %{"id" => "welcome", "variables" => %{"name" => "Amira"}}
             }

      assert update.body == %{"scheduled_at" => "2026-12-24T09:00:00Z"}
    end

    test "send one recipient address as a list, in send and batch" do
      respond()
      one = %{to: "amira@example.com", cc: "ops@example.com", bcc: "audit@example.com", reply_to: "support@acme.com"}
      Isent.Emails.send(client(), Map.merge(@email, one))
      Isent.Emails.batch(client(), [Map.merge(@email, one), [to: ["lee@example.com"], reply_to: "s@acme.com"]])
      Isent.Emails.send(client(), %{"to" => "zoe@example.com", "subject" => "Hi"})

      lists = %{
        "to" => ["amira@example.com"],
        "cc" => ["ops@example.com"],
        "bcc" => ["audit@example.com"],
        "reply_to" => ["support@acme.com"]
      }

      assert [send, batch, string_keys] = requests()
      assert send.body == Map.merge(%{"from" => @email.from, "subject" => "Hi", "text" => "Hello"}, lists)

      assert batch.body == [
               send.body,
               %{"to" => ["lee@example.com"], "reply_to" => ["s@acme.com"]}
             ]

      assert string_keys.body == %{"to" => ["zoe@example.com"], "subject" => "Hi"}
    end

    test "a batch refuses attachments and scheduling before any request" do
      attachment = Isent.Attachment.from_binary("hi", "hi.txt")

      for extra <- [
            %{attachments: [attachment]},
            %{"scheduled_at" => "in 1 hour"},
            [scheduled_at: ~U[2030-01-01 09:00:00Z]]
          ] do
        assert_raise ArgumentError, ~r/email 1: (attachments|scheduled_at) is not supported in a batch/, fn ->
          Isent.Emails.batch(client(), [@email, Enum.into(extra, @email)])
        end
      end

      assert requests() == []

      respond()
      Isent.Emails.batch(client(), [Map.merge(@email, %{attachments: [], scheduled_at: nil})])
      assert [_] = requests()
    end

    test "keep empty lists as lists" do
      respond()
      Topics.update(client(), "con_1", [])
      Isent.Templates.create(client(), name: "Welcome", variables: [])
      assert [[], %{"variables" => []}] = Enum.map(requests(), & &1.body)
    end

    test "an empty keyword list on an object field is an empty object" do
      respond()
      Isent.Emails.send(client(), to: "a@example.com", headers: [], template: [id: "welcome", variables: []])
      Isent.Emails.batch(client(), [%{"to" => "a@example.com", "headers" => [], "template" => %{"variables" => []}}])
      Isent.Contacts.create(client(), %{email: "a@example.com", properties: []})
      Isent.Events.send(client(), event: "signed_up", email: "a@example.com", payload: [])
      Isent.Segments.create(client(), name: "All", filter: [])

      assert [send, batch, contact, event, segment] = Enum.map(requests(), & &1.body)
      assert %{"headers" => %{}, "template" => %{"id" => "welcome", "variables" => %{}}} = send
      assert [%{"headers" => %{}, "template" => %{"variables" => %{}}}] = batch
      assert %{"properties" => %{}} = contact
      assert %{"payload" => %{}} = event
      assert %{"filter" => %{}} = segment
    end

    test "free-form data keeps its empty lists, whatever the key is called" do
      respond()
      Isent.Events.send(client(), event: "e", email: "a@example.com", payload: %{"headers" => [], "filter" => []})
      Isent.Contacts.create(client(), %{email: "a@example.com", properties: %{template: []}})

      assert [event, contact] = Enum.map(requests(), & &1.body)
      assert %{"payload" => %{"headers" => [], "filter" => []}} = event
      assert %{"properties" => %{"template" => []}} = contact
    end

    test "encode path segments but keep @ and + readable" do
      respond()
      Isent.Contacts.get(client(), "zoë+news@example.com")
      Isent.Templates.get(client(), "a/b c")

      assert [contact, template] = requests()
      assert contact.path == "/v1/contacts/zo%C3%AB+news@example.com"
      assert template.path == "/v1/templates/a%2Fb%20c"
    end

    test "refuse an empty id, . and .. before any request" do
      for id <- ["", ".", ".."] do
        assert_raise ArgumentError, ~r/id/, fn -> Isent.Domains.get(client(), id) end
        assert_raise ArgumentError, ~r/id/, fn -> Deliveries.replay(client(), "wh_1", id) end
        assert_raise ArgumentError, ~r/id/, fn -> Topics.list(client(), id) end
      end

      assert requests() == []

      respond()
      Isent.Domains.get(client(), "...")
      assert request!().path == "/v1/domains/..."
    end

    test "drop nil query parameters and stringify the rest" do
      respond()
      Isent.Suppressions.list(client(), %{reason: :complaint, search: nil, limit: 50})
      assert request!().query == %{"reason" => "complaint", "limit" => "50"}
    end

    test "honour a trailing slash in the base URL" do
      respond()
      Isent.Domains.list(client(base_url: "https://api.isent.test/v1/"))
      assert request!().path == "/v1/domains"
    end

    test "raise on a body that cannot be JSON" do
      assert_raise ArgumentError, ~r/cannot be encoded as JSON/, fn ->
        Isent.Emails.send(client(), %{to: {:not, :json}})
      end
    end
  end

  describe "idempotency" do
    test "emails.send, emails.batch and events.send get a UUID v7 Idempotency-Key" do
      respond()
      Isent.Emails.send(client(), @email)
      Isent.Emails.batch(client(), [@email])
      Isent.Events.send(client(), %{event: "signed_up", email: "amira@example.com"})

      keys = Enum.map(requests(), & &1.headers["idempotency-key"])
      assert length(Enum.uniq(keys)) == 3
      for key <- keys, do: assert(key =~ ~r/^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/)
    end

    test "idempotency_key: overrides the generated key" do
      respond()
      Isent.Emails.send(client(), @email, idempotency_key: "order-123")
      assert request!().headers["idempotency-key"] == "order-123"
    end

    test "a blank key counts as none: one is generated and kept across retries" do
      for opts <- [[idempotency_key: ""], [idempotency_key: "  "], [headers: [{"Idempotency-Key", ""}]]] do
        respond_sequence([{503, "", []}, @ok])
        assert {:ok, %{id: "em_1"}} = Isent.Emails.send(client(), @email, opts)
        assert [first, second] = requests()
        assert first.headers["idempotency-key"] =~ ~r/^[0-9a-f]{8}-[0-9a-f]{4}-7/
        assert second.headers["idempotency-key"] == first.headers["idempotency-key"]
      end
    end

    test "a key passed as a header is used once" do
      respond()
      Isent.Emails.send(client(), @email, headers: [{"Idempotency-Key", "order-9"}])
      assert request!().headers["idempotency-key"] == "order-9"
    end

    # A client-wide key would make every later send a replay of the first: the idempotent operations ignore it and
    # send their own key, once; a per-call key (option or header) is used; other operations send none.
    test "a client-wide Idempotency-Key is ignored by emails.send, emails.batch and events.send" do
      client = client(headers: [{"Idempotency-Key", "client-wide"}])

      sends = [
        fn opts -> Isent.Emails.send(client, @email, opts) end,
        fn opts -> Isent.Emails.batch(client, [@email], opts) end,
        fn opts -> Isent.Events.send(client, %{event: "signed_up", email: "amira@example.com"}, opts) end
      ]

      for send <- sends do
        respond()
        send.([])
        send.([])
        send.(idempotency_key: " ")
        send.(headers: [{"Idempotency-Key", "per-call-header"}])
        send.(idempotency_key: "per-call-option")

        keys =
          for request <- requests() do
            assert Enum.count(request.headers, fn {name, _} -> name == "idempotency-key" end) == 1
            request.headers["idempotency-key"]
          end

        {generated, given} = Enum.split(keys, 3)
        assert length(Enum.uniq(generated)) == 3

        for key <- generated,
            do: assert(key =~ ~r/^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/)

        assert given == ["per-call-header", "per-call-option"]
      end

      respond()
      Isent.Contacts.create(client, %{email: "a@example.com"})
      refute Map.has_key?(request!().headers, "idempotency-key")
    end

    test "other operations send no Idempotency-Key, even when asked" do
      respond()
      Isent.Contacts.create(client(), %{email: "a@example.com"}, idempotency_key: "nope")
      Isent.Contacts.create(client(), %{email: "a@example.com"}, headers: [{"Idempotency-Key", "nope"}])
      Isent.Domains.list(client(headers: %{"idempotency-key" => "nope"}))

      for request <- requests(), do: refute(Map.has_key?(request.headers, "idempotency-key"))
    end

    test "replays are visible on the response" do
      respond(200, %{"id" => "em_1"}, [{"idempotent-replayed", "true"}])
      assert {:ok, response} = Isent.Emails.send(client(), @email, with_response: true)
      assert Response.idempotent_replayed?(response)
    end
  end

  describe "retries" do
    test "a GET is retried on 5xx, then succeeds" do
      respond_sequence([@server_error, @server_error, @ok])

      assert {:ok, %{id: "em_1"}} = Isent.Emails.get(client(), "em_1")
      assert length(requests()) == 3
      assert_received {:slept, first}
      assert_received {:slept, second}
      assert first in 0..500
      assert second in 0..1000
    end

    test "an idempotent send is retried with the same Idempotency-Key" do
      respond_sequence([{503, "", []}, @ok])

      assert {:ok, %{id: "em_1"}} = Isent.Emails.send(client(), @email)
      assert [first, second] = requests()
      assert first.headers["idempotency-key"] == second.headers["idempotency-key"]
      assert first.raw_body == second.raw_body
    end

    test "a POST without an idempotency key is not retried" do
      respond_sequence([@server_error, @ok])

      assert {:error, %Error{name: :internal_server_error, status_code: 500}} =
               Isent.Contacts.create(client(), %{email: "a@example.com"})

      assert length(requests()) == 1
      refute_received {:slept, _}
    end

    test "PATCH and DELETE are not retried" do
      respond(500, %{"statusCode" => 500, "name" => "internal_server_error", "message" => "Boom."})
      assert {:error, _} = Isent.Domains.update(client(), "dom_1", %{tls: "enforced"})
      assert {:error, _} = Isent.Domains.delete(client(), "dom_1")
      assert length(requests()) == 2
    end

    test "501 and 4xx other than 429 are not retried" do
      respond(501, %{"statusCode" => 501, "name" => "not_implemented", "message" => "No."})
      assert {:error, %Error{name: :not_implemented}} = Isent.Domains.list(client())

      respond(422, %{"statusCode" => 422, "name" => "validation_error", "message" => "Bad."})
      assert {:error, %Error{name: :validation_error}} = Isent.Domains.list(client())

      assert length(requests()) == 2
    end

    test "stop after max_retries and return the last error" do
      respond_sequence([@server_error])

      assert {:error, %Error{name: :internal_server_error}} = Isent.Domains.list(client(max_retries: 3))
      assert length(requests()) == 4

      respond_sequence([@server_error])
      assert {:error, _} = Isent.Domains.list(client(max_retries: 0))
      assert length(requests()) == 1
    end

    test "429 waits retry-after seconds" do
      limited =
        {429, %{"statusCode" => 429, "name" => "rate_limit_exceeded", "message" => "Slow down."},
         [{"retry-after", "2"}]}

      respond_sequence([limited, @ok])

      assert {:ok, _} = Isent.Domains.list(client())
      assert_received {:slept, 2000}
    end

    test "retry-after can be an HTTP date" do
      at = DateTime.utc_now() |> DateTime.add(5, :second) |> Calendar.strftime("%a, %d %b %Y %H:%M:%S GMT")
      respond_sequence([{503, "", [{"retry-after", at}]}, @ok])

      assert {:ok, _} = Isent.Domains.list(client())
      assert_received {:slept, ms}
      assert ms in 3000..5000
    end

    test "a retry-after over 60 seconds is not waited for" do
      limited =
        {429, %{"statusCode" => 429, "name" => "daily_limit_reached", "message" => "Tomorrow."},
         [{"retry-after", "3600"}]}

      respond_sequence([limited, @ok])

      assert {:error, %Error{name: :daily_limit_reached, status_code: 429, headers: %{"retry-after" => "3600"}}} =
               Isent.Domains.list(client())

      assert length(requests()) == 1
    end

    test "transport errors are retried and reported as network_error" do
      respond_with(fn _ -> {:transport_error, :econnrefused} end)

      assert {:error, %Error{name: :network_error, status_code: nil, message: message}} =
               Isent.Domains.list(client(max_retries: 1))

      assert message =~ "connection refused"
      assert length(requests()) == 2
    end

    test "timeouts are reported as timeout" do
      respond_sequence([{:transport_error, :timeout}, @ok])
      assert {:ok, _} = Isent.Emails.send(client(), @email)

      respond_with(fn _ -> {:transport_error, :timeout} end)
      assert {:error, %Error{name: :timeout}} = Isent.Contacts.create(client(), %{email: "a@example.com"})
    end

    test "backoff is full jitter over 0.5 s, 1 s, 2 s ... capped at 8 s" do
      assert Isent.Request.backoff_delay(0, fn -> 0.999 end) == 499
      assert Isent.Request.backoff_delay(2, fn -> 0.5 end) == 1000
      assert Isent.Request.backoff_delay(10, fn -> 1.0 end) == 8000
      assert Isent.Request.backoff_delay(3, fn -> 0.0 end) == 0
    end

    test "parse_retry_after/2 reads the three HTTP-date forms, all GMT" do
      now = ~U[1994-11-06 08:49:32Z]
      assert Isent.Request.parse_retry_after("Sun, 06 Nov 1994 08:49:37 GMT", now) == 5000
      assert Isent.Request.parse_retry_after("Sunday, 06-Nov-94 08:49:37 GMT", now) == 5000
      assert Isent.Request.parse_retry_after("Sun Nov  6 08:49:37 1994", now) == 5000
      assert Isent.Request.parse_retry_after("Sun Nov 16 08:49:37 1994", now) == 10 * 86_400_000 + 5000
      assert Isent.Request.parse_retry_after("Thursday, 03-Dec-26 10:00:07 GMT", ~U[2026-12-03 10:00:00Z]) == 7000
      assert Isent.Request.parse_retry_after("Sun, 31 Feb 1994 08:49:37 GMT", now) == nil
    end

    test "parse_retry_after/2" do
      now = ~U[2026-12-03 10:00:00Z]
      assert Isent.Request.parse_retry_after("3", now) == 3000
      assert Isent.Request.parse_retry_after(" 1.5 ", now) == 1500
      assert Isent.Request.parse_retry_after("Thu, 03 Dec 2026 10:00:07 GMT", now) == 7000
      assert Isent.Request.parse_retry_after("Thu, 03 Dec 2026 09:00:00 GMT", now) == 0
      assert Isent.Request.parse_retry_after("soon", now) == nil
      assert Isent.Request.parse_retry_after("Thu, 03 Dec 2026 10:00:07 PST", now) == nil
      assert Isent.Request.parse_retry_after(nil, now) == nil
    end
  end

  describe "errors" do
    test "parse the API error body" do
      respond(
        403,
        %{"statusCode" => 403, "name" => "sending_paused", "message" => "Sending is paused."},
        [{"x-request-id", "req_123"}]
      )

      assert {:error, %Error{} = error} = Isent.Emails.send(client(), @email)
      assert error.name == :sending_paused
      assert error.message == "Sending is paused."
      assert error.status_code == 403
      assert error.request_id == "req_123"
      assert Exception.message(error) == "sending_paused: Sending is paused. (HTTP 403) [request req_123]"
    end

    test "every API error name in the spec is an atom" do
      for name <- Isent.Error.api_names() do
        respond(400, %{"statusCode" => 400, "name" => Atom.to_string(name), "message" => "x"})
        assert {:error, %Error{name: ^name}} = Isent.Domains.create(client(), %{name: "x"})
      end
    end

    test "an unknown error name stays a string; the status is the HTTP status" do
      respond(418, %{"statusCode" => 0, "name" => "brand_new_error", "message" => "New."})
      assert {:error, %Error{name: "brand_new_error", status_code: 418}} = Isent.Domains.create(client(), %{name: "x"})
    end

    test "an error without an isent body is unknown_error" do
      respond(502, "<html>Bad gateway</html>")

      assert {:error, %Error{name: :unknown_error, status_code: 502, message: message}} =
               Isent.Domains.create(client(), %{name: "x"})

      assert message =~ "502"
    end

    test "a 2xx that is not JSON is unknown_error" do
      respond(200, "not json")
      assert {:error, %Error{name: :unknown_error, status_code: 200}} = Isent.Domains.create(client(), %{name: "x"})
    end

    test "an empty 2xx body is nil data" do
      respond(204, "")
      assert {:ok, nil} = Isent.Domains.delete(client(), "dom_1")
    end

    test "no API key: missing_api_key, and nothing is sent" do
      respond()
      assert {:error, %Error{name: :missing_api_key, status_code: nil}} = Isent.Domains.list(%{client() | api_key: nil})
      assert requests() == []
    end

    test "bang variants raise the error" do
      respond(404, %{"statusCode" => 404, "name" => "not_found", "message" => "No such email."})

      error = assert_raise Error, fn -> Isent.Emails.get!(client(), "em_404") end
      assert error.name == :not_found
    end
  end

  describe "responses" do
    test "with_response: true returns data, status and headers" do
      respond(201, %{"id" => "dom_1"}, [
        {"ratelimit-limit", "10"},
        {"ratelimit-remaining", "9"},
        {"ratelimit-reset", "1"}
      ])

      assert {:ok, %Response{data: %{id: "dom_1"}, status: 201} = response} =
               Isent.Domains.create(client(), %{name: "mail.acme.com"}, with_response: true)

      assert Response.rate_limit(response) == %{limit: 10, remaining: 9, reset: 1}
      assert Response.header(response, "RateLimit-Limit") == "10"
      refute Response.idempotent_replayed?(response)
    end

    test "rate_limit/1 is nil for missing headers" do
      assert Response.rate_limit(%Response{status: 200}) == %{limit: nil, remaining: nil, reset: nil}
    end

    test "bang with with_response: true returns the response" do
      respond(200, %{"id" => "em_1"})
      assert %Response{data: %{id: "em_1"}} = Isent.Emails.get!(client(), "em_1", with_response: true)
    end
  end
end
