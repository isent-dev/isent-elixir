defmodule Isent.ApiKeyCreated do
  @moduledoc """
  What `Isent.ApiKeys.create/1` returns: the new key, with its `token` (returned only here: store it now).

  It reads like every other response map (`key.token`, `key[:token]`, `%{token: token} = key`), and encodes to
  JSON with the real token. `inspect/2`, and so `IO.inspect`, Logger and crash reports, show the token as
  `"[redacted]"`. Keys the SDK does not know yet are in `extra`, and readable with `key[name]`.

  `expires_at` is when the key stops working (`nil` when it never does); `parent_key_id` is the key it was created
  with (`nil` when a person created it). A key created with an API key is revoked with it, and expires when it does.
  """

  use Isent.SecretData,
    secret: :token,
    fields: [
      :object,
      :id,
      :name,
      :token_prefix,
      :permission,
      :domain_id,
      :last_used_at,
      :created_at,
      :expires_at,
      :parent_key_id,
      :token
    ]

  @type t :: %__MODULE__{
          object: String.t(),
          id: String.t(),
          name: String.t(),
          token_prefix: String.t(),
          permission: String.t(),
          domain_id: String.t() | nil,
          last_used_at: String.t() | nil,
          created_at: String.t(),
          expires_at: String.t() | nil,
          parent_key_id: String.t() | nil,
          token: String.t(),
          extra: %{optional(atom() | String.t()) => term()}
        }
end
