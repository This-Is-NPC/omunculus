defmodule Omunculus.Tools.PutArtifact do
  @moduledoc """
  Builtin `put_artifact` tool: writes the next version of an artifact of
  the run's conversation (`docs/design.md §10`). The content is `data`, a
  JSON object kept as `application/json`, `content` text of a
  `media_type`, or `base64` bytes of one (an image, a PDF). With `base`,
  the number of the version it builds on (0 for none), the write is
  refused when another version came since. Optional `retention` (`"saved"`
  or `"temp"`) marks permanent deliverables vs temporary artifacts
  auto-purged after `[store].temp_ttl_days`. The store keeps it and
  numbers the version, unless the content equals the latest version's,
  which then stands.
  """

  alias Omunculus.{Artifacts, Attachments, Config}
  alias Omunculus.Tools.{Args, Out}

  @spec run(map) :: map
  def run(%{args: args, view: view, config_path: config_path}) do
    versions = view["artifacts"] || []

    with nil <- Args.missing(args, ~w(name kind)),
         {:ok, media_type, content} <- content(args),
         {:ok, base} <- base(args),
         {:ok, retention} <- retention(args),
         {:ok, config} <- Config.load(config_path),
         :ok <-
           Artifacts.check(
             config.store,
             versions,
             args["name"],
             args["kind"],
             media_type,
             byte_size(content),
             base,
             retention
           ) do
      body =
        %{"name" => args["name"], "kind" => args["kind"], "media_type" => media_type}
        |> Map.merge(Artifacts.payload(content))
        |> Args.put_present("note", args)
        |> then(&if base, do: Map.put(&1, "base", base), else: &1)
        |> Artifacts.put_retention(retention)

      case Artifacts.unchanged(versions, args["name"], media_type, content, retention) do
        %{"version" => version} ->
          Out.ok("#{args["name"]} version #{version} already holds this content", [])

        nil ->
          version = Artifacts.next(args["name"], versions)

          Out.ok("put #{args["name"]} version #{version}", [
            %{"type" => "artifact", "body" => body}
          ])
      end
    else
      message when is_binary(message) -> Out.fail(message)
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail(Out.failure(reason))
    end
  end

  defp base(%{"base" => base}) when is_integer(base) and base >= 0, do: {:ok, base}
  defp base(%{"base" => _invalid}), do: {:error, "base must be a version number, or 0"}
  defp base(_args), do: {:ok, nil}

  defp retention(%{"retention" => nil}), do: {:ok, nil}

  defp retention(%{"retention" => value}) do
    if Artifacts.valid_retention?(value),
      do: {:ok, value},
      else: {:error, "retention must be saved or temp"}
  end

  defp retention(_args), do: {:ok, nil}

  defp content(%{"data" => data} = args) when is_map(data) do
    if Map.has_key?(args, "content") or Map.has_key?(args, "media_type"),
      do: {:error, "data is the whole content: give no content or media_type with it"},
      else: {:ok, "application/json", Jason.encode!(data, pretty: true)}
  end

  defp content(%{"data" => _data}), do: {:error, "data must be an object"}

  defp content(%{"base64" => data} = args) do
    cond do
      Map.has_key?(args, "content") or Map.has_key?(args, "data") ->
        {:error, "give one of data, content or base64"}

      message = Args.missing(args, ~w(media_type)) ->
        {:error, "base64 needs its media_type (#{message})"}

      true ->
        with {:ok, bytes} <- Attachments.decode(data), do: {:ok, args["media_type"], bytes}
    end
  end

  defp content(args) do
    case Args.missing(args, ~w(content media_type)) do
      nil ->
        {:ok, args["media_type"], args["content"]}

      message ->
        {:error,
         "give data, or content with its media_type, or base64 with its media_type (#{message})"}
    end
  end
end
