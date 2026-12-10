defmodule Isent.ApiKeys do
  @moduledoc "Keys for the API and SMTP."

  use Isent.Resource

  operation(:list,
    id: "apiKeys.list",
    method: :get,
    path: "/api-keys",
    doc: """
    Lists the API keys that work now: revoked and expired keys are left out. Tokens are never returned again;
    `token_prefix` identifies a key. Each key has `expires_at` (`nil` when it never expires) and `parent_key_id` (the
    key it was created with, `nil` when a person created it).
    """
  )

  operation(:create,
    id: "apiKeys.create",
    method: :post,
    path: "/api-keys",
    input: :body,
    as: Isent.ApiKeyCreated,
    doc: """
    Creates an API key. The token is in this response only: store it now. Returns an `Isent.ApiKeyCreated`, whose
    `inspect` redacts the token.

    A key created with an API key is tied to it (`parent_key_id`): revoking that key revokes this one too, and it
    expires when that key does (`expires_at`). To rotate a key, create the replacement in the dashboard or with a key
    you keep. A team holds at most 50 active keys; past that, this answers 422 until a key is revoked.

    Params: `name` (required), `permission` (`full_access` or `sending_access`), `domain_id` (the one domain a
    sending-access key may send from) and `mode` (`live` or `test`).
    """
  )

  operation(:delete,
    id: "apiKeys.delete",
    method: :delete,
    path: "/api-keys/{id}",
    args: [:id],
    doc: """
    Revokes an API key: requests with it fail from now on. The keys created with it (their `parent_key_id`) are
    revoked too, and the keys they created.
    """
  )
end
