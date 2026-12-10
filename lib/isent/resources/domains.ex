defmodule Isent.Domains do
  @moduledoc "Sending domains and their DNS records."

  use Isent.Resource

  operation(:list, id: "domains.list", method: :get, path: "/domains", doc: "Lists your domains.")

  operation(:create,
    id: "domains.create",
    method: :post,
    path: "/domains",
    input: :body,
    doc: """
    Adds a domain and returns the DNS records to publish. Counts toward the plan's domains.

    Params: `name` (required), `region`, `return_path`, `open_tracking`, `click_tracking`, `tls` (`opportunistic` or
    `enforced`), `tracking_subdomain` and `receiving`.
    """
  )

  operation(:get,
    id: "domains.get",
    method: :get,
    path: "/domains/{id}",
    args: [:id],
    doc: "Retrieves a domain with its DNS records and their status."
  )

  operation(:update,
    id: "domains.update",
    method: :patch,
    path: "/domains/{id}",
    args: [:id],
    input: :body,
    doc: """
    Updates a domain's tracking, TLS, sending and receiving settings.

    Params: `open_tracking`, `click_tracking`, `tls` (`opportunistic` or `enforced`), `tracking_subdomain`,
    `sending`, `receiving`, `ip_pool` (`shared` or `dedicated`) and `dedicated_ip_id`; `nil` removes
    `tracking_subdomain` and clears `dedicated_ip_id`.
    """
  )

  operation(:delete,
    id: "domains.delete",
    method: :delete,
    path: "/domains/{id}",
    args: [:id],
    doc: "Deletes a domain. Its queued and scheduled emails are canceled (status `canceled`, the reason in `error`)."
  )

  operation(:verify,
    id: "domains.verify",
    method: :post,
    path: "/domains/{id}/verify",
    args: [:id],
    doc: "Checks every DNS record now and returns the result."
  )
end
