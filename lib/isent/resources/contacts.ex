defmodule Isent.Contacts do
  @moduledoc """
  Your audience. Contacts are addressed by id or email address. Topic subscriptions are in
  `Isent.Contacts.Topics`.

  A contact's `properties` are your own data: they come back as a string-keyed map.
  """

  use Isent.Resource

  operation(:list,
    id: "contacts.list",
    method: :get,
    path: "/contacts",
    input: :query,
    stream: :stream,
    doc: "One page of contacts, newest first. Params: `search`, `segment_id`, `limit` (1 to 100) and `after`."
  )

  operation(:create,
    id: "contacts.create",
    method: :post,
    path: "/contacts",
    input: :body,
    doc: """
    Creates a contact. Counts toward the marketing plan's contacts.

    Params: `email` (required), `first_name`, `last_name`, `unsubscribed`, `properties` (your own keys, sent as
    given), `topics` (a list of `%{id: ..., subscribed: ...}`: the topic's `id` and `subscribed`) and `segment_ids`.
    """
  )

  operation(:get,
    id: "contacts.get",
    method: :get,
    path: "/contacts/{id}",
    args: [:id],
    doc: "Retrieves a contact by id or email address."
  )

  operation(:update,
    id: "contacts.update",
    method: :patch,
    path: "/contacts/{id}",
    args: [:id],
    input: :body,
    doc: """
    Updates a contact. Properties are merged. Set `unsubscribed` to opt out of all marketing email.

    Params: `first_name`, `last_name`, `unsubscribed`, `properties` (your own keys, sent as given) and `topics` (a
    list of `%{id: ..., subscribed: ...}`: the topic's `id` and `subscribed`).
    """
  )

  operation(:delete,
    id: "contacts.delete",
    method: :delete,
    path: "/contacts/{id}",
    args: [:id],
    doc: "Deletes a contact (by id or email address)."
  )
end

defmodule Isent.Contacts.Topics do
  @moduledoc "A contact's topic subscriptions."

  use Isent.Resource

  operation(:list,
    id: "contacts.topics.list",
    method: :get,
    path: "/contacts/{id}/topics",
    args: [:id],
    doc: "Lists the contact's subscription to every topic."
  )

  operation(:update,
    id: "contacts.topics.update",
    method: :patch,
    path: "/contacts/{id}/topics",
    args: [:id],
    input: :body,
    body_type: :list,
    doc: """
    Subscribes or unsubscribes a contact, and returns the subscriptions after the change:

        Isent.Contacts.Topics.update("amira@example.com", [%{id: "top_...", subscribed: false}])

    Params: a list of `%{id: ..., subscribed: ...}`, the topic's `id` and whether the contact is `subscribed`.
    """
  )
end
