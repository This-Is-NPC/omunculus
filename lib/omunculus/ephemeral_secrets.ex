defmodule Omunculus.EphemeralSecrets do
  @moduledoc """
  In-memory ephemeral secrets store backed by a protected ETS table.

  Secrets are scoped per `{expanded_config_path, work_or_conversation_id}`,
  kept strictly in RAM (never persisted to disk or logged), automatically swept
  when their TTL expires, and optionally wiped immediately after their first
  tool invocation (`one_shot: true`).
  """

  use GenServer

  @table __MODULE__
  @default_ttl_ms 300_000
  @max_ttl_ms 1_800_000
  @sweep_interval_ms 30_000

  @type scope_key :: term()

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Stores `value` under `{scope_key, name}` in memory.

  Options:
    * `:ttl_ms` - lifetime in milliseconds (default `300_000`, capped at `1_800_000`).
    * `:one_shot` - whether `consume/1` deletes this entry after use (default `true`).
  """
  @spec put(scope_key(), String.t(), String.t(), keyword()) :: :ok
  def put(scope_key, name, value, opts \\ [])

  def put(scope_key, name, value, opts)
      when is_binary(name) and name != "" and is_binary(value) and value != "" and is_list(opts) do
    ttl_ms = normalize_ttl(Keyword.get(opts, :ttl_ms, @default_ttl_ms))
    one_shot = Keyword.get(opts, :one_shot, true) == true
    call_if_running({:put, scope_key, name, value, ttl_ms, one_shot}, :ok)
  end

  def put(_scope_key, _name, _value, _opts), do: :ok

  @doc """
  Returns all non-expired secrets for `scope_key` as a map containing both
  `NAME => value` and `OMUNCULUS_SECRET_NAME => value`, deleting any expired
  entries encountered.
  """
  @spec for_scope(scope_key()) :: %{String.t() => String.t()}
  def for_scope(scope_key) do
    call_if_running({:for_scope, scope_key}, %{})
  end

  @doc """
  Immediately deletes all entries for `scope_key` where `one_shot` is `true`
  or the entry has expired.
  """
  @spec consume(scope_key()) :: :ok
  def consume(scope_key) do
    call_if_running({:consume, scope_key}, :ok)
  end

  @doc """
  Deletes all entries for `scope_key` (e.g. on work completion or cancellation).
  """
  @spec clear(scope_key()) :: :ok
  def clear(scope_key) do
    call_if_running({:clear, scope_key}, :ok)
  end

  @impl true
  def init(_opts) do
    table = :ets.new(@table, [:named_table, :protected, :set, read_concurrency: true])
    schedule_sweep()
    {:ok, %{table: table}}
  end

  @impl true
  def handle_call(
        {:put, scope_key, name, value, ttl_ms, one_shot},
        _from,
        %{table: table} = state
      ) do
    entry = %{
      value: value,
      one_shot: one_shot,
      expires_at_ms: System.monotonic_time(:millisecond) + ttl_ms
    }

    :ets.insert(table, {{scope_key, name}, entry})
    {:reply, :ok, state}
  end

  def handle_call({:for_scope, scope_key}, _from, %{table: table} = state) do
    now = System.monotonic_time(:millisecond)

    secrets =
      table
      |> :ets.match_object({{scope_key, :_}, :_})
      |> Enum.reduce(%{}, fn {{^scope_key, name} = key, %{value: value, expires_at_ms: exp}},
                             acc ->
        if exp <= now do
          :ets.delete(table, key)
          acc
        else
          acc
          |> Map.put(name, value)
          |> Map.put("OMUNCULUS_SECRET_" <> name, value)
        end
      end)

    {:reply, secrets, state}
  end

  def handle_call({:consume, scope_key}, _from, %{table: table} = state) do
    now = System.monotonic_time(:millisecond)

    table
    |> :ets.match_object({{scope_key, :_}, :_})
    |> Enum.each(fn {key, %{one_shot: one_shot, expires_at_ms: exp}} ->
      if one_shot or exp <= now do
        :ets.delete(table, key)
      end
    end)

    {:reply, :ok, state}
  end

  def handle_call({:clear, scope_key}, _from, %{table: table} = state) do
    :ets.match_delete(table, {{scope_key, :_}, :_})
    {:reply, :ok, state}
  end

  @impl true
  def handle_info(:sweep, %{table: table} = state) do
    now = System.monotonic_time(:millisecond)

    expired =
      :ets.foldl(
        fn {key, %{expires_at_ms: exp}}, acc ->
          if exp <= now, do: [key | acc], else: acc
        end,
        [],
        table
      )

    Enum.each(expired, &:ets.delete(table, &1))
    schedule_sweep()
    {:noreply, state}
  end

  defp schedule_sweep do
    Process.send_after(self(), :sweep, @sweep_interval_ms)
  end

  defp normalize_ttl(ttl_ms) when is_integer(ttl_ms) and ttl_ms > 0 do
    min(ttl_ms, @max_ttl_ms)
  end

  defp normalize_ttl(_ttl_ms), do: @default_ttl_ms

  defp call_if_running(message, fallback) do
    case GenServer.whereis(__MODULE__) do
      nil ->
        fallback

      pid ->
        try do
          GenServer.call(pid, message)
        catch
          :exit, _reason -> fallback
        end
    end
  end
end
