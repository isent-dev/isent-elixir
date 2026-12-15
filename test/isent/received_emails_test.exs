defmodule Isent.ReceivedEmailsTest do
  use ExUnit.Case, async: true

  import Isent.TestHelpers

  alias Isent.ReceivedEmails
  alias Isent.ReceivedEmails.Attachments

  test "streams pages with the original filters and the last received id" do
    respond_sequence([
      {200, %{data: [%{id: "em_2", direction: "inbound"}], has_more: true}, []},
      {200, %{data: [%{id: "em_1", direction: "inbound"}], has_more: false}, []}
    ])

    assert [%{id: "em_2", direction: "inbound"}, %{id: "em_1"}] =
             client() |> ReceivedEmails.stream(query: "Q1 & Q2", limit: 1) |> Enum.to_list()

    assert [first, second] = requests()
    assert first.query == %{"limit" => "1", "query" => "Q1 & Q2"}
    assert second.query == Map.put(first.query, "after", "em_2")
  end

  test "decodes attachment metadata but leaves message header names unchanged" do
    respond(200, %{
      envelope_recipient: "a+b@example.com",
      received_at: "2026-12-14T09:00:00Z",
      headers: %{"subject" => "Hello", "X-Note" => "Keep me"},
      in_reply_to: nil,
      html: nil,
      text: "Hi!",
      attachments: [%{id: nil, available: false, disposition: "inline", content_id: "abc", size: 12}]
    })

    assert {:ok, message} = ReceivedEmails.get(client(), "em_1")
    assert message.envelope_recipient == "a+b@example.com"
    assert message.received_at == "2026-12-14T09:00:00Z"
    assert message.headers == %{"subject" => "Hello", "X-Note" => "Keep me"}
    assert message.in_reply_to == nil
    assert message.html == nil
    assert message.text == "Hi!"
    assert [%{id: nil, available: false, disposition: "inline", content_id: "abc", size: 12}] = message.attachments
  end

  test "downloads preserve all bytes and expose headers through with_response" do
    for file <- [<<0, 255, 13, 10>>, "", "  ", ~s({"id": "file"})] do
      respond(200, file, [{"content-type", "application/octet-stream"}, {"content-disposition", "attachment"}])

      assert {:ok, %Isent.Response{data: ^file, status: 200} = response} =
               Attachments.download(client(), "em_1", "att_1", with_response: true)

      assert Isent.Response.header(response, "content-disposition") == "attachment"
      assert request!().headers["accept"] == "application/octet-stream"
    end
  end

  test "downloads return JSON API errors with request metadata" do
    respond(404, %{name: "not_found", message: "Missing attachment."}, [{"x-request-id", "req_1"}])

    assert {:error,
            %Isent.Error{status_code: 404, name: :not_found, message: "Missing attachment.", request_id: "req_1"}} =
             Attachments.download(client(), "em_1", "att_missing")
  end
end
