defmodule Isent.Suppressions do
  @moduledoc "Addresses isent will not send to."

  use Isent.Resource

  operation(:list,
    id: "suppressions.list",
    method: :get,
    path: "/suppressions",
    input: :query,
    stream: :stream,
    doc:
      "One page of suppressions. Params: `reason` (`bounce`, `complaint`, `unsubscribe` or `manual`), `search`, `limit` (1 to 100) and `after`."
  )

  operation(:create,
    id: "suppressions.create",
    method: :post,
    path: "/suppressions",
    input: :body,
    doc: """
    Suppresses an address. Idempotent: an address already on the list is returned as is.

    Params: `email` (required) and `detail`.
    """
  )

  operation(:delete,
    id: "suppressions.delete",
    method: :delete,
    path: "/suppressions/{email}",
    args: [:email],
    doc: """
    Removes a suppression, by address or id: isent can send to it again. Complaint suppressions cannot be removed
    (409 `conflict`).
    """
  )
end
