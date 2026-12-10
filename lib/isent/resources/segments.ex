defmodule Isent.Segments do
  @moduledoc """
  Groups of contacts to send broadcasts to. Membership is in `Isent.Segments.Contacts`. A segment's `filter` is
  your own data: it comes back as a string-keyed map.
  """

  use Isent.Resource

  operation(:list, id: "segments.list", method: :get, path: "/segments", doc: "Lists segments.")

  operation(:create,
    id: "segments.create",
    method: :post,
    path: "/segments",
    input: :body,
    doc: """
    Creates a segment.

    Params: `name` (required) and `filter` (sent as given).
    """
  )

  operation(:get,
    id: "segments.get",
    method: :get,
    path: "/segments/{id}",
    args: [:id],
    doc: "Retrieves a segment."
  )

  operation(:update,
    id: "segments.update",
    method: :patch,
    path: "/segments/{id}",
    args: [:id],
    input: :body,
    doc: """
    Updates a segment.

    Params: `name` and `filter` (sent as given; `nil` clears it).
    """
  )

  operation(:delete,
    id: "segments.delete",
    method: :delete,
    path: "/segments/{id}",
    args: [:id],
    doc: "Deletes a segment. Contacts stay; only the segment goes."
  )
end

defmodule Isent.Segments.Contacts do
  @moduledoc "Segment membership."

  use Isent.Resource

  operation(:add,
    id: "segments.contacts.add",
    method: :post,
    path: "/segments/{id}/contacts",
    args: [:id],
    input: :body,
    doc: """
    Adds contacts to a segment, by `contact_ids` or `emails`; unknown contacts are skipped.

        Isent.Segments.Contacts.add("seg_...", %{emails: ["amira@example.com"]})
    """
  )

  operation(:remove,
    id: "segments.contacts.remove",
    method: :delete,
    path: "/segments/{id}/contacts/{contactId}",
    args: [:id, :contact_id],
    doc: "Removes a contact from a segment."
  )
end
