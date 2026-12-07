defmodule Omunculus.Model.Retry do
  @moduledoc """
  How an HTTP model adapter retries a request: a model's `retries` in
  `[models.<name>]` sends it again that many times on a rate limit (429),
  a timeout (408) or a server error (500, 502, 503, 504) or a dropped
  connection, after the delay the server's `Retry-After` asks for, or a
  growing one; without `retries`, a failed request fails the call.
  """

  @transport_reasons [
    :timeout,
    :closed,
    :econnrefused,
    :econnreset,
    :ehostunreach,
    :enetunreach,
    :nxdomain,
    :etimedout,
    :connect_timeout,
    :checkout_timeout
  ]

  @spec options(non_neg_integer | nil) :: keyword
  def options(nil), do: [retry: false]
  def options(retries), do: [retry: :transient, max_retries: retries]

  @doc """
  Whether a model failure `reason` may be retried against the model's
  configured fallback chain: rate limits (429), auth failures (401/403),
  request timeouts (408), server errors (5xx), and transport/connection
  timeouts return `true`; invalid request or validation errors return `false`.
  """
  @spec fallback_eligible?(term) :: boolean
  def fallback_eligible?({adapter, reason}) when adapter in [:anthropic, :openai, :command],
    do: fallback_eligible?(reason)

  def fallback_eligible?({:http, status, _body})
      when status in [401, 403, 408, 429] or status in 500..599,
      do: true

  def fallback_eligible?({:http, status})
      when status in [401, 403, 408, 429] or status in 500..599,
      do: true

  def fallback_eligible?(%Req.TransportError{}), do: true

  def fallback_eligible?(%{__struct__: struct})
      when struct in [Mint.TransportError, Mint.HTTPError],
      do: true

  def fallback_eligible?(%{__exception__: true, reason: reason})
      when reason in @transport_reasons,
      do: true

  def fallback_eligible?(reason) when reason in @transport_reasons, do: true
  def fallback_eligible?({:timeout, _}), do: true
  def fallback_eligible?({:transport, _}), do: true
  def fallback_eligible?({:connection, _}), do: true
  def fallback_eligible?({:auth, _}), do: true
  def fallback_eligible?({:auth, _, _}), do: true
  def fallback_eligible?(_reason), do: false
end
