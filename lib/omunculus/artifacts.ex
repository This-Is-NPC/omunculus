defmodule Omunculus.Artifacts do
  @moduledoc """
  The documents agents make and hand on: typed, versioned, immutable
  records of a conversation (`docs/design.md §10`). A version is described
  by `%{"name", "kind", "version", "media_type", "bytes", "sha256"}` with
  optional `"note"` and `"retention"` (`"saved"` or `"temp"`, defaulting
  to `"saved"` when omitted), which the `artifact` event that carries it
  holds. Its content, text or bytes (an image, a PDF), is kept by
  `Omunculus.Attachments`, the one backend: a backend is what `put/5`,
  `put/6`, and `read/2` use to keep content and give it back.
  """

  alias Omunculus.Attachments

  @retentions ~w(saved temp)

  @type retention :: String.t()
  @type version :: %{String.t() => term}

  @doc "The supported artifact retention policies."
  @spec retentions() :: [retention]
  def retentions, do: @retentions

  @doc "Whether `value` is a supported artifact retention policy (`\"saved\"` or `\"temp\"`)."
  @spec valid_retention?(term) :: boolean
  def valid_retention?(value), do: value in @retentions

  @doc "Validates an optional retention value (`nil`, `\"saved\"`, or `\"temp\"`)."
  @spec validate_retention(term) :: :ok | {:error, {:artifact, {:invalid, :retention}}}
  def validate_retention(nil), do: :ok
  def validate_retention(value) when value in @retentions, do: :ok
  def validate_retention(_invalid), do: {:error, {:artifact, {:invalid, :retention}}}

  @doc """
  The effective retention policy of an artifact record or retention value
  (`"saved"` or `"temp"`). Missing or `nil` retention (including older events)
  defaults to `"saved"` so deliverables are never accidentally swept.
  """
  @spec retention_of(map | String.t() | nil) :: retention
  def retention_of(%{"retention" => retention}) when retention in @retentions, do: retention
  def retention_of(%{retention: retention}) when retention in @retentions, do: retention
  def retention_of(retention) when retention in @retentions, do: retention
  def retention_of(_record), do: "saved"

  @doc "Puts a validated optional `\"retention\"` onto `record`, leaving it unchanged when `nil`."
  @spec put_retention(map, retention | nil) :: map
  def put_retention(record, retention) when retention in @retentions,
    do: Map.put(record, "retention", retention)

  def put_retention(record, nil), do: record

  @doc "Keeps `content` for a version of `name`, as the backend describes it."
  @spec put(Attachments.store(), String.t(), term, term, binary, keyword) ::
          {:ok, Attachments.meta()} | {:error, {:artifact | :attachment, term}}
  def put(store, name, kind, media_type, content, opts \\ []) do
    retention = Keyword.get(opts, :retention)

    with :ok <- valid_kind(kind),
         :ok <- validate_retention(retention),
         {:ok, meta} <- Attachments.put(store, name, media_type, content) do
      {:ok, put_retention(meta, retention)}
    end
  end

  @doc """
  Whether the next version of `name` may be written among `versions`: a
  kind that is a lowercase word and the name's own, a name, media type and
  size the backend accepts, a valid optional retention, and, when `base` is
  given, that it is still the number of the name's latest version (0 for none).
  """
  @spec check(
          Attachments.store(),
          [version],
          term,
          term,
          term,
          non_neg_integer,
          term,
          term
        ) :: :ok | {:error, {:artifact | :attachment, term}}
  def check(store, versions, name, kind, media_type, size, base, retention \\ nil) do
    current = Enum.count(versions, &(&1["name"] == name))

    with :ok <- valid_kind(kind),
         :ok <- validate_retention(retention),
         :ok <- Attachments.validate(store, name, media_type, size),
         :ok <- same_kind(name, kind, versions) do
      if is_nil(base) or base == current,
        do: :ok,
        else: {:error, {:artifact, {:conflict, name, base, current}}}
    end
  end

  defp valid_kind(kind) do
    if is_binary(kind) and Regex.match?(~r/\A[a-z][a-z0-9_-]*\z/, kind),
      do: :ok,
      else: {:error, {:artifact, {:invalid, :kind}}}
  end

  defp same_kind(name, kind, versions) do
    case kind(name, versions) do
      nil -> :ok
      ^kind -> :ok
      other -> {:error, {:artifact, {:kind, name, other}}}
    end
  end

  @doc """
  The content an `artifact` action's body carries: its `content` text, or
  its `base64` bytes. Nothing, or an empty content, is `:no_content`.
  """
  @spec content(map) :: {:ok, binary} | {:error, {:artifact, :no_content} | {:attachment, term}}
  def content(%{"base64" => data}) do
    with {:ok, bytes} <- Attachments.decode(data), do: non_empty(bytes)
  end

  def content(%{"content" => text}) when is_binary(text), do: non_empty(text)
  def content(_body), do: {:error, {:artifact, :no_content}}

  defp non_empty(""), do: {:error, {:artifact, :no_content}}
  defp non_empty(bytes), do: {:ok, bytes}

  @doc """
  The body field that carries `content`: as `content` when it is text,
  else as `base64`. `content/1` reads either back to the same bytes.
  """
  @spec payload(binary) :: %{String.t() => String.t()}
  def payload(content) do
    if String.valid?(content),
      do: %{"content" => content},
      else: %{"base64" => Base.encode64(content)}
  end

  @doc "The content of `version`, as the backend keeps it."
  @spec read(Attachments.store(), version) :: {:ok, binary} | {:error, {:attachment, term}}
  def read(store, %{"sha256" => sha256}) do
    with {:ok, path} <- Attachments.path(store, sha256) do
      case File.read(path) do
        {:ok, content} -> {:ok, content}
        {:error, reason} -> {:error, {:attachment, reason}}
      end
    end
  end

  @doc "The kind `name` already has among `versions`, or nil."
  @spec kind(String.t(), [version]) :: String.t() | nil
  def kind(name, versions) do
    case Enum.find(versions, &(&1["name"] == name)) do
      nil -> nil
      version -> version["kind"]
    end
  end

  @doc "The number the next version of `name` takes."
  @spec next(String.t(), [version]) :: pos_integer
  def next(name, versions), do: 1 + Enum.count(versions, &(&1["name"] == name))

  @doc """
  The latest version of `name` when it already holds `content` of
  `media_type` (the same SHA-256 and media type, and matching `retention`
  when given), else nil. Such a write makes no new version. The kind is
  the name's own, which `check/8` keeps.
  """
  @spec unchanged([version], String.t(), term, binary, retention | nil) :: version | nil
  def unchanged(versions, name, media_type, content, retention \\ nil) do
    sha256 = :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

    case find(versions, name, nil) do
      %{"sha256" => ^sha256, "media_type" => ^media_type} = latest ->
        if is_nil(retention) or retention_of(latest) == retention, do: latest, else: nil

      _other ->
        nil
    end
  end

  @doc "The version of `name` numbered `number`, the latest when it is nil."
  @spec find([version], String.t(), integer | nil) :: version | nil
  def find(versions, name, number) do
    named = Enum.filter(versions, &(&1["name"] == name))
    if number, do: Enum.find(named, &(&1["version"] == number)), else: List.last(named)
  end

  @doc "The versions grouped by artifact, in the order the artifacts first appear."
  @spec group([version]) :: [%{String.t() => term}]
  def group(versions) do
    versions
    |> Enum.uniq_by(&{&1["name"], &1["conversation_id"]})
    |> Enum.map(fn %{"name" => name, "kind" => kind} = version ->
      group = %{
        "name" => name,
        "kind" => kind,
        "versions" =>
          Enum.filter(
            versions,
            &(&1["name"] == name and &1["conversation_id"] == version["conversation_id"])
          )
      }

      if is_binary(version["conversation_id"]),
        do: Map.put(group, "conversation_id", version["conversation_id"]),
        else: group
    end)
  end
end
