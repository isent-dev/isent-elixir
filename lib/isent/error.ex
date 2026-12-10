defmodule Isent.Error do
  @moduledoc """
  Every failure, from the API or from the client. Branch on `:name`, not on `:message`.

  `:name` is an atom:

    * an API error name from the spec, such as `:validation_error`, `:not_found`, `:rate_limit_exceeded`,
      `:monthly_quota_exceeded` or `:sending_paused` (see `api_names/0`);
    * or a client error: `:missing_api_key` (no key configured, nothing was sent), `:network_error`,
      `:timeout`, `:unknown_error` (a response without an isent error body, or a body that is not JSON) or
      `:invalid_attachment` (an attachment URL that could not be downloaded, see `Isent.Attachment.from_url/2`).

  An error name the API adds after this SDK version arrives as a string.

  `:status_code` is the HTTP status, `nil` when no response arrived. `:request_id` is the platform request id
  from the response headers, worth quoting to support. `:headers` holds the error response's headers
  (lowercased), for example `retry-after` on a 429; it is empty when no response arrived.
  """

  @api_names ~w(
    validation_error missing_api_key invalid_api_key restricted_api_key forbidden not_found conflict
    rate_limit_exceeded daily_quota_exceeded monthly_quota_exceeded plan_limit_reached sending_restricted
    daily_limit_reached email_not_verified sending_paused invalid_from_address invalid_attachment
    invalid_scheduled_at invalid_idempotency_key invalid_idempotent_request concurrent_idempotent_requests
    invalid_signature not_implemented internal_server_error
  )a

  @client_names [:network_error, :timeout, :unknown_error]

  @name_lookup Map.new(@api_names ++ @client_names, &{Atom.to_string(&1), &1})

  defexception [:name, :message, :status_code, request_id: nil, headers: %{}]

  @typedoc "An error name: an atom for every name this SDK knows, a string for one added to the API later."
  @type name :: atom() | String.t()

  @type t :: %__MODULE__{
          name: name(),
          message: String.t(),
          status_code: non_neg_integer() | nil,
          request_id: String.t() | nil,
          headers: %{optional(String.t()) => String.t()}
        }

  @impl true
  def message(%__MODULE__{name: name, message: message, status_code: status, request_id: request_id}) do
    status = if status, do: " (HTTP #{status})", else: ""
    request = if request_id, do: " [request #{request_id}]", else: ""
    "#{name}: #{message}#{status}#{request}"
  end

  @doc "The error names the API documents, as atoms."
  @spec api_names() :: [atom(), ...]
  def api_names, do: @api_names

  @doc """
  The atom for a known error name, or the string itself for an unknown one.

      iex> Isent.Error.name_from_string("not_found")
      :not_found
      iex> Isent.Error.name_from_string("brand_new_error")
      "brand_new_error"
  """
  @spec name_from_string(String.t()) :: name()
  def name_from_string(name) when is_binary(name), do: Map.get(@name_lookup, name, name)
end
