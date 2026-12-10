defmodule Isent.WebhookWithSecret do
  @moduledoc """
  What `Isent.Webhooks.create/1` and `Isent.Webhooks.rotate_secret/1` return: the endpoint, with its
  `signing_secret` (`whsec_...`, returned only by these two).

  It reads like every other response map (`webhook.signing_secret`, `webhook[:signing_secret]`,
  `%{signing_secret: secret} = webhook`), and encodes to JSON with the real secret. `inspect/2`, and so
  `IO.inspect`, Logger and crash reports, show the secret as `"[redacted]"`. Keys the SDK does not know yet are in
  `extra`, and readable with `webhook[name]`.
  """

  use Isent.SecretData,
    secret: :signing_secret,
    fields: [:object, :id, :url, :description, :events, :status, :failing_since, :created_at, :signing_secret]

  @type t :: %__MODULE__{
          object: String.t(),
          id: String.t(),
          url: String.t(),
          description: String.t() | nil,
          events: [String.t()],
          status: String.t(),
          failing_since: String.t() | nil,
          created_at: String.t(),
          signing_secret: String.t(),
          extra: %{optional(atom() | String.t()) => term()}
        }
end
