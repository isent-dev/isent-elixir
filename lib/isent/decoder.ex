defmodule Isent.Decoder do
  @moduledoc false
  # Turns a JSON-decoded response (string keys) into SDK data: every key the spec defines becomes an atom with
  # exactly its wire name; unknown keys stay strings. Free-form maps that hold the caller's own data keep string
  # keys all the way down and are never atomized.

  # Every property name in the OpenAPI document's schemas (request, response and webhook payloads). The contract
  # test checks this list against the spec.
  @known_keys ~w(
    added alias attachments attempt automation_id available bcc bounceSubType bounceType broadcast_id cc click_tracking
    contact_id contact_ids contacts_count content contentType content_id content_type created_at data dedicated_ip_id
    default_subscription delayType deleted description detail diagnostic direction disposition dns_provider domain_id
    duration_ms editor email email_id emails envelope_recipient error event event_id event_type events expiresAt
    expires_at failing_since fallback feedbackType filename filter first_name from has_more headers html id in_reply_to
    inbox_id ipAddress ip_pool key last_attempt_at last_checked_at last_event last_name last_used_at limit_reached link
    message message_id mode name next_attempt_at object occurred_at open_tracking parent_key_id payload permission preview
    preview_text priority properties published_version reason received_at receiving recipient_count recipients record
    records region reply_to required response_body response_status return_path runs scheduled_at segment_id segment_ids
    sending sent_at signing_secret size smtpResponse source_email_id status statusCode subject subscribed tags template
    template_id text thread_id tls to token token_prefix topic_id topics tracking_subdomain ttl type unsubscribed
    updated_at url userAgent value variables verified_at visibility webhook_id
  )

  @atoms Map.new(@known_keys, &{&1, String.to_atom(&1)})

  # Keys whose map value is the caller's own data (free-form objects in the spec). A list under one of these keys
  # (a template's `variables` definitions) is decoded normally.
  @opaque_keys ~w(properties headers variables filter payload)

  @doc false
  @spec known_keys() :: [String.t()]
  def known_keys, do: @known_keys

  @doc false
  @spec decode(term()) :: term()
  def decode(value), do: decode(value, :default)

  # Delivery events and sandbox events contain free-form `data`.
  defp decode(map, context) when is_map(map) do
    Map.new(map, fn {key, value} -> {Map.get(@atoms, key, key), decode_value(key, value, context)} end)
  end

  defp decode(list, context) when is_list(list), do: Enum.map(list, &decode(&1, context))
  defp decode(value, _context), do: value

  defp decode_value(key, value, _context) when key in @opaque_keys and is_map(value), do: value
  defp decode_value("data", value, :email_event) when is_map(value), do: value
  defp decode_value("event", value, _context) when is_map(value), do: decode(value, :email_event)
  defp decode_value("events", value, _context) when is_list(value), do: Enum.map(value, &decode(&1, :email_event))
  defp decode_value(_key, value, _context), do: decode(value, :default)
end
