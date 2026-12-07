defmodule Omunculus.Artifacts.GC do
  @moduledoc """
  Reference-counted TTL garbage collection for temporary artifact blobs.

  Reads append-only `events` rows through `Omunculus.Store.Query` (never
  mutating or deleting events), partitions referenced `sha256` digests into
  protected versus expired `"temp"` artifacts, and deletes unreferenced blob
  files from `[store] attachments`.
  """

  alias Omunculus.{Artifacts, Attachments}
  alias Omunculus.Store.{Connection, Query}

  @seconds_per_day 86_400

  @type summary :: %{
          expired_artifacts: non_neg_integer,
          deleted_blobs: non_neg_integer,
          kept_shared_blobs: non_neg_integer
        }

  @empty_summary %{expired_artifacts: 0, deleted_blobs: 0, kept_shared_blobs: 0}

  @doc """
  Sweeps expired `"temp"` artifact blobs older than `[store] temp_ttl_days`
  days before `now` (default `DateTime.utc_now()`), keeping any `sha256` still
  referenced by a `"saved"` (or legacy nil-retention) artifact, an unexpired
  `"temp"` artifact, or any conversation attachment/prompt event.
  """
  @spec sweep(Connection.t(), map, keyword) :: {:ok, summary} | {:error, term}
  def sweep(conn, config, opts \\ [])

  def sweep(_conn, %{store: %{temp_ttl_days: nil}}, _opts), do: {:ok, @empty_summary}
  def sweep(_conn, %{store: %{attachments: nil}}, _opts), do: {:ok, @empty_summary}

  def sweep(conn, %{store: %{temp_ttl_days: ttl_days, attachments: dir} = store}, opts)
      when is_integer(ttl_days) and ttl_days > 0 and is_binary(dir) do
    now = Keyword.get(opts, :now, DateTime.utc_now())
    cutoff = DateTime.add(now, -ttl_days * @seconds_per_day, :second)

    with {:ok, events} <- load_events(conn) do
      {protected_shas, expired_artifacts, expired_shas} = partition_events(events, cutoff)
      sweep_expired(store, protected_shas, expired_artifacts, expired_shas)
    end
  end

  def sweep(_conn, _config, _opts), do: {:ok, @empty_summary}

  defp load_events(conn) do
    Query.all(
      conn,
      """
      SELECT type, body, at FROM events
      WHERE type = 'artifact'
         OR type IN ('prompt', 'reply', 'attach', 'attachment')
         OR json_extract(body, '$.attachments') IS NOT NULL
      ORDER BY sequence
      """
    )
  end

  defp partition_events(events, cutoff) do
    Enum.reduce(events, {MapSet.new(), 0, MapSet.new()}, &accumulate_event(&1, &2, cutoff))
  end

  defp accumulate_event(event, {protected, expired_count, expired_shas} = acc, cutoff) do
    case decode_body(event.body) do
      {:ok, body} ->
        classify_event(
          event.type,
          body,
          event.at,
          cutoff,
          protected,
          expired_count,
          expired_shas
        )

      :error ->
        acc
    end
  end

  defp classify_event("artifact", body, at, cutoff, protected, expired_count, expired_shas) do
    sha = valid_sha(body["sha256"])

    if Artifacts.retention_of(body) == "temp" and expired?(at, cutoff) do
      expired_shas = if sha, do: MapSet.put(expired_shas, sha), else: expired_shas
      {protected, expired_count + 1, expired_shas}
    else
      protected = if sha, do: MapSet.put(protected, sha), else: protected
      {protected, expired_count, expired_shas}
    end
  end

  defp classify_event(_type, body, _at, _cutoff, protected, expired_count, expired_shas) do
    protected =
      body
      |> attachment_shas()
      |> Enum.reduce(protected, &MapSet.put(&2, &1))

    {protected, expired_count, expired_shas}
  end

  defp sweep_expired(store, protected_shas, expired_artifacts, expired_shas) do
    expired_shas
    |> Enum.reduce_while({:ok, {0, 0}}, fn sha, {:ok, {deleted, kept}} ->
      if MapSet.member?(protected_shas, sha) do
        {:cont, {:ok, {deleted, kept + 1}}}
      else
        case remove_blob(store, sha) do
          :deleted -> {:cont, {:ok, {deleted + 1, kept}}}
          :missing -> {:cont, {:ok, {deleted, kept}}}
          {:error, _reason} = error -> {:halt, error}
        end
      end
    end)
    |> case do
      {:ok, {deleted_blobs, kept_shared_blobs}} ->
        {:ok,
         %{
           expired_artifacts: expired_artifacts,
           deleted_blobs: deleted_blobs,
           kept_shared_blobs: kept_shared_blobs
         }}

      {:error, _reason} = error ->
        error
    end
  end

  defp remove_blob(store, sha) do
    case Attachments.path(store, sha) do
      {:ok, path} ->
        case File.rm(path) do
          :ok -> :deleted
          {:error, :enoent} -> :missing
          {:error, reason} -> {:error, {:attachment, reason}}
        end

      {:error, {:attachment, :not_found}} ->
        :missing

      {:error, _reason} = error ->
        error
    end
  end

  defp decode_body(raw) when is_binary(raw) do
    case Jason.decode(raw) do
      {:ok, body} when is_map(body) -> {:ok, body}
      _other -> :error
    end
  end

  defp decode_body(_raw), do: :error

  defp attachment_shas(body) do
    from_list =
      case body["attachments"] do
        list when is_list(list) ->
          for item when is_map(item) <- list,
              sha = valid_sha(item["sha256"]),
              not is_nil(sha),
              do: sha

        _other ->
          []
      end

    case valid_sha(body["sha256"]) do
      nil -> from_list
      sha -> [sha | from_list]
    end
  end

  defp valid_sha(value) when is_binary(value) and value != "", do: value
  defp valid_sha(_value), do: nil

  defp expired?(at, cutoff) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, created_at, _offset} -> DateTime.compare(created_at, cutoff) == :lt
      {:error, _reason} -> false
    end
  end

  defp expired?(_at, _cutoff), do: false
end
