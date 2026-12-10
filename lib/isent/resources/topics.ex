defmodule Isent.Topics do
  @moduledoc "Subscription preferences."

  use Isent.Resource

  operation(:list, id: "topics.list", method: :get, path: "/topics", doc: "Lists topics.")

  operation(:create,
    id: "topics.create",
    method: :post,
    path: "/topics",
    input: :body,
    doc: """
    Creates a topic.

    Params: `name` (required), `description`, `default_subscription` (`opt_in` or `opt_out`) and `visibility`
    (`public` or `private`).
    """
  )

  operation(:get, id: "topics.get", method: :get, path: "/topics/{id}", args: [:id], doc: "Retrieves a topic.")

  operation(:update,
    id: "topics.update",
    method: :patch,
    path: "/topics/{id}",
    args: [:id],
    input: :body,
    doc: """
    Updates a topic.

    Params: `name`, `description` (`nil` clears it), `default_subscription` (`opt_in` or `opt_out`) and `visibility`
    (`public` or `private`).
    """
  )

  operation(:delete, id: "topics.delete", method: :delete, path: "/topics/{id}", args: [:id], doc: "Deletes a topic.")
end
