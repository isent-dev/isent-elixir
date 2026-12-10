defmodule Isent.Broadcasts do
  @moduledoc "Marketing email to a segment."

  import Kernel, except: [send: 2]
  use Isent.Resource

  operation(:list,
    id: "broadcasts.list",
    method: :get,
    path: "/broadcasts",
    input: :query,
    stream: :stream,
    doc: "One page of broadcasts, newest first. Params: `limit` (1 to 100) and `after`."
  )

  operation(:create,
    id: "broadcasts.create",
    method: :post,
    path: "/broadcasts",
    input: :body,
    doc: """
    Creates a draft broadcast. Content can use `{{first_name}}`, `{{last_name}}`, `{{email}}`, contact
    properties and `{{{unsubscribe_url}}}`.

    Params: `name`, `segment_id`, `topic_id`, `template_id`, `from`, `reply_to`, `subject`, `preview_text`, `html`
    and `text`.
    """
  )

  operation(:get,
    id: "broadcasts.get",
    method: :get,
    path: "/broadcasts/{id}",
    args: [:id],
    doc: "Retrieves a broadcast."
  )

  operation(:update,
    id: "broadcasts.update",
    method: :patch,
    path: "/broadcasts/{id}",
    args: [:id],
    input: :body,
    doc: """
    Updates a draft broadcast.

    Params: `name`, `segment_id`, `topic_id`, `template_id`, `from`, `reply_to`, `subject`, `preview_text`, `html`
    and `text`; `nil` clears `segment_id`, `topic_id`, `template_id`, `from`, `reply_to`, `preview_text`, `html` and
    `text`.
    """
  )

  operation(:delete,
    id: "broadcasts.delete",
    method: :delete,
    path: "/broadcasts/{id}",
    args: [:id],
    doc: "Deletes a broadcast."
  )

  operation(:cancel,
    id: "broadcasts.cancel",
    method: :post,
    path: "/broadcasts/{id}/cancel",
    args: [:id],
    doc: "Cancels a broadcast. Emails already handed off still deliver; the rest are canceled."
  )

  operation(:send,
    id: "broadcasts.send",
    method: :post,
    path: "/broadcasts/{id}/send",
    args: [:id],
    input: :optional_body,
    doc: "Sends a broadcast now, or at `scheduled_at` (`%{scheduled_at: ...}`: ISO 8601, a `DateTime` or text)."
  )
end
