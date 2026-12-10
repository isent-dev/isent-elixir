defmodule Isent.Templates do
  @moduledoc "Reusable content with variables. Templates are addressed by id or alias."

  use Isent.Resource

  operation(:list, id: "templates.list", method: :get, path: "/templates", doc: "Lists templates.")

  operation(:create,
    id: "templates.create",
    method: :post,
    path: "/templates",
    input: :body,
    doc: """
    Creates a template as a draft; publish it to use it.

    Params: `name` (required), `alias`, `subject`, `preview_text` (the preheader inbox lists show after the subject;
    sends add it to the top of the html, hidden), `from`, `reply_to`, `html`, `text` and `variables`, a list of
    `%{key: ..., type: ..., fallback: ..., required: ...}`: each variable's `key`, its `type` (`string`, `number`,
    `url` or `date`), a `fallback`, and `required` (`true`: a send fails unless it passes the variable; `false`:
    optional, empty without a fallback; left out: the fallback, else the send fails).
    """
  )

  operation(:get,
    id: "templates.get",
    method: :get,
    path: "/templates/{id}",
    args: [:id],
    doc: "Retrieves a template by id or alias."
  )

  operation(:update,
    id: "templates.update",
    method: :patch,
    path: "/templates/{id}",
    args: [:id],
    input: :body,
    doc: """
    Changes the draft; the published version is unchanged until you publish. Setting `html` makes the template an
    html template (`editor: "html"`). A key left out is unchanged; `nil` clears `alias`, `preview_text`, `from`,
    `reply_to` and `text`.

    Params: `name`, `alias`, `subject`, `preview_text`, `from`, `reply_to`, `html`, `text` and `variables`, a list
    of `%{key: ..., type: ..., fallback: ..., required: ...}` with `key`, `type` (`string`, `number`, `url` or
    `date`), `fallback` and `required`, as in `create/1`.
    """
  )

  operation(:delete,
    id: "templates.delete",
    method: :delete,
    path: "/templates/{id}",
    args: [:id],
    doc: "Deletes a template."
  )

  operation(:publish,
    id: "templates.publish",
    method: :post,
    path: "/templates/{id}/publish",
    args: [:id],
    doc: "Snapshots the draft as a new version that sends use."
  )
end
