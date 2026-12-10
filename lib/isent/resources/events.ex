defmodule Isent.Events do
  @moduledoc """
  Start automations from your app.

      Isent.Events.send(%{event: "signed_up", email: "amira@example.com", payload: %{"plan" => "pro"}})

  `send` is idempotent: the SDK sends a UUID v7 `Idempotency-Key` for you; pass `idempotency_key:` to choose
  your own.
  """

  import Kernel, except: [send: 2]
  use Isent.Resource

  operation(:send,
    id: "events.send",
    method: :post,
    path: "/events",
    input: :body,
    idempotent: true,
    doc: """
    Sends an event, which starts a run in every active automation it triggers.

    Params: `event` (required), `contact_id` or `email`, and `payload` (your own keys, sent as given).
    """
  )
end
