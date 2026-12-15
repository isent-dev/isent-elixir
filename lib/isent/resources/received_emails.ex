defmodule Isent.ReceivedEmails do
  @moduledoc """
  List inbound emails and read their contents. Use `Isent.ReceivedEmails.Attachments` to download an attachment.
  """

  use Isent.Resource

  operation(:list,
    id: "receivedEmails.list",
    method: :get,
    path: "/received-emails",
    input: :query,
    stream: :stream,
    doc: """
    Lists one page of received emails without their bodies. Filter by `recipient`, `query` or `domain_id`.
    Set the page size with `limit` and continue with the last email id as `after`.
    """
  )

  operation(:get,
    id: "receivedEmails.get",
    method: :get,
    path: "/received-emails/{id}",
    args: [:id],
    doc: "Retrieves an inbound email with its text, HTML, headers and attachment metadata."
  )
end

defmodule Isent.ReceivedEmails.Attachments do
  @moduledoc "Attachments of received emails."

  use Isent.Resource

  operation(:download,
    id: "receivedEmails.attachments.download",
    method: :get,
    path: "/received-emails/{id}/attachments/{attachment_id}",
    args: [:id, :attachment_id],
    response: :binary,
    doc: """
    Downloads the bytes of an available attachment as a binary. Pass the received email id and the
    attachment id from `Isent.ReceivedEmails.get/1`. Use `with_response: true` to read response headers.
    """
  )
end
