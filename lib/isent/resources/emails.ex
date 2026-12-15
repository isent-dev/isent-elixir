defmodule Isent.Emails do
  @moduledoc """
  Send, schedule, retrieve and cancel email.

      {:ok, %{id: id}} =
        Isent.Emails.send(%{
          from: "Acme <hello@mail.acme.com>",
          to: ["amira@example.com"],
          subject: "Your invoice",
          html: "<p>Thanks for your order.</p>",
          attachments: [Isent.Attachment.from_path!("invoice.pdf")],
          tags: [%{name: "category", value: "invoice"}]
        })

  `send` and `batch` are idempotent: the SDK sends a UUID v7 `Idempotency-Key` for you (and so retries them
  safely); pass `idempotency_key:` to choose your own.
  """

  import Kernel, except: [send: 2]
  use Isent.Resource

  operation(:send,
    id: "emails.send",
    method: :post,
    path: "/emails",
    input: :body,
    idempotent: true,
    prepare: :email,
    doc: """
    Sends an email now, or at `scheduled_at`. Suppressed recipients are skipped. Attachments total at most 3 MB.

    `to`, `cc`, `bcc` and `reply_to` take one address or a list (one address is sent as a list of one). Use a `template` (`%{id: "welcome", variables:
    %{...}}`) or `from`, `subject` and `html` or `text`.

    Params: `from`, `to` (required), `cc`, `bcc`, `reply_to`, `subject`, `html`, `text`, `tags` (a list of
    `%{name: ..., value: ...}`, each with a `name` and a `value`), `headers` (sent as given), `attachments` (see
    `Isent.Attachment` for `filename`, base64 `content`, `content_type`, `url` and optional inline `content_id`),
    `scheduled_at` (ISO 8601, a `DateTime` or text such as `"in 1 hour"`) and `template` (the template's `id`
    and its `variables`, sent as given).
    """
  )

  operation(:simulate,
    id: "emails.simulate",
    method: :post,
    path: "/sandbox/emails",
    prepare: :simulation,
    input: :body,
    doc: """
    Previews a message and simulates an event without delivering email. Supply `from`, `to` (one address or
    a list), `subject`, `event` and at least one of `html` or `text`. Optionally pass a map of `variables`.

    Choose `email.delivered`, `email.bounced`, `email.complained` or `email.received` for `event`.
    """
  )

  operation(:batch,
    id: "emails.batch",
    method: :post,
    path: "/emails/batch",
    input: :body,
    body_type: :list,
    idempotent: true,
    prepare: :batch,
    doc: """
    Sends up to 100 emails in one request, validated together: if one is invalid, none is sent. No
    attachments or scheduling: an email with `attachments` or `scheduled_at` raises an `ArgumentError`, and nothing
    is sent.

    Each email takes the params of `send/1` but `attachments` and `scheduled_at`: `from`, `to` (required), `cc`, `bcc`,
    `reply_to`, `subject`, `html`, `text`, `tags` (each with a `name` and a `value`), `headers` and `template` (its
    `id` and `variables`).
    """
  )

  operation(:list,
    id: "emails.list",
    method: :get,
    path: "/emails",
    input: :query,
    stream: :stream,
    doc: "One page of sent emails, newest first, without bodies. Params: `limit` (1 to 100) and `after` (an id)."
  )

  operation(:get,
    id: "emails.get",
    method: :get,
    path: "/emails/{id}",
    args: [:id],
    doc: """
    Retrieves an email with its content and delivery events. Attachment metadata includes `contentType`
    and an optional `content_id` for inline attachments.
    """
  )

  operation(:update,
    id: "emails.update",
    method: :patch,
    path: "/emails/{id}",
    args: [:id],
    input: :body,
    doc:
      "Reschedules a scheduled email. Params: `scheduled_at` (ISO 8601, a `DateTime` or text such as `\"in 1 hour\"`)."
  )

  operation(:cancel,
    id: "emails.cancel",
    method: :post,
    path: "/emails/{id}/cancel",
    args: [:id],
    doc: "Cancels a scheduled email. Cancels are not announced by webhook."
  )
end
