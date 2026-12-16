defmodule Omunculus.Server.Config do
  @moduledoc """
  Loads the server's TOML registry: run and stream limits, the projects,
  and the optional TCP listener, whose `host` and `port` come together
  with the `[auth]` token verifier.
  """

  @enforce_keys [:limits, :max_connections, :projects, :http, :auth, :nodes, :projects_root]
  defstruct @enforce_keys

  @type node_entry :: %{
          id: String.t(),
          url: String.t() | nil,
          socket: String.t() | nil,
          token_env: String.t() | nil,
          token: String.t() | nil
        }

  @type t :: %__MODULE__{
          limits: map,
          max_connections: pos_integer,
          projects: %{String.t() => String.t()},
          http: %{host: :inet.ip_address(), port: pos_integer} | nil,
          projects_root: String.t() | nil,
          auth:
            %{
              issuer: String.t(),
              audience: String.t(),
              algorithm: String.t(),
              public_key: String.t(),
              admin_subjects: [String.t()]
            }
            | nil,
          nodes: [node_entry]
        }

  @spec load(String.t()) :: {:ok, %__MODULE__{}} | {:error, term}
  def load(path) do
    dir = Path.dirname(Path.expand(path))

    with true <- File.regular?(path) || {:error, {:server, :missing, path}},
         {:ok, data} <- Toml.decode_file(path),
         :ok <- keys(data, ~w(server auth projects nodes)),
         {:ok, server} <- server(data["server"], dir),
         {:ok, auth} <- auth(data["auth"], server.http, dir),
         {:ok, projects} <- projects(data["projects"], dir),
         {:ok, nodes} <- nodes(data["nodes"], dir) do
      {:ok,
       struct!(__MODULE__, Map.merge(server, %{auth: auth, projects: projects, nodes: nodes}))}
    end
  end

  defp server(data, dir) when is_map(data) do
    with :ok <-
           keys(
             data,
             ~w(host port max_concurrent max_queue queue_timeout_ms max_connections projects_root)
           ),
         {:ok, http} <- http(data["host"], data["port"]),
         {:ok, projects_root} <- projects_root(data["projects_root"], dir),
         concurrent when is_integer(concurrent) and concurrent > 0 <- data["max_concurrent"],
         queue when is_integer(queue) and queue >= 0 <- data["max_queue"],
         timeout when is_integer(timeout) and timeout > 0 <- data["queue_timeout_ms"],
         connections when is_integer(connections) and connections > 0 <- data["max_connections"] do
      {:ok,
       %{
         http: http,
         projects_root: projects_root,
         max_connections: connections,
         limits: %{max_concurrent: concurrent, max_queue: queue, queue_timeout_ms: timeout}
       }}
    else
      _ -> {:error, {:server, :invalid_listener}}
    end
  end

  defp server(_, _dir), do: {:error, {:server, :missing_listener}}

  defp projects_root(nil, _dir), do: {:ok, nil}

  defp projects_root(path, dir) when is_binary(path) and path != "",
    do: {:ok, Path.expand(path, dir)}

  defp projects_root(_path, _dir), do: :error

  defp http(nil, nil), do: {:ok, nil}

  defp http(host, port) when is_binary(host) and is_integer(port) and port in 1..65_535 do
    with {:ok, ip} <- parse_ip(host), do: {:ok, %{host: ip, port: port}}
  end

  defp http(_host, _port), do: {:error, :invalid_http}

  defp auth(nil, nil, _dir), do: {:ok, nil}
  defp auth(_data, nil, _dir), do: {:error, {:server, :auth_without_listener}}

  defp auth(data, _http, dir) when is_map(data) do
    with :ok <- keys(data, ~w(issuer audience algorithm public_key admin_subjects)),
         issuer when is_binary(issuer) and issuer != "" <- data["issuer"],
         audience when is_binary(audience) and audience != "" <- data["audience"],
         algorithm when algorithm in ~w(RS256 ES256) <- data["algorithm"],
         key when is_binary(key) and key != "" <- data["public_key"],
         key_path = Path.expand(key, dir),
         true <- File.regular?(key_path),
         {:ok, admin_subjects} <- admin_subjects(Map.get(data, "admin_subjects")) do
      {:ok,
       %{
         issuer: issuer,
         audience: audience,
         algorithm: algorithm,
         public_key: key_path,
         admin_subjects: admin_subjects
       }}
    else
      _ -> {:error, {:server, :invalid_auth}}
    end
  end

  defp auth(_, _http, _dir), do: {:error, {:server, :missing_auth}}

  defp admin_subjects(nil), do: {:ok, []}

  defp admin_subjects(subjects) when is_list(subjects) do
    if Enum.all?(subjects, &(is_binary(&1) and &1 != "")),
      do: {:ok, Enum.uniq(subjects)},
      else: {:error, :invalid_admin_subjects}
  end

  defp admin_subjects(_subjects), do: {:error, :invalid_admin_subjects}

  @doc """
  Writes `[projects.<id>] config = "<config>"` into the registry file at
  `path`; the rest of the file keeps what it holds.
  """
  @spec add_project(String.t(), String.t(), String.t()) :: :ok | {:error, term}
  def add_project(path, id, config) do
    with {:ok, data} <- Toml.decode_file(path) do
      projects = data |> Map.get("projects", %{}) |> Map.put(id, %{"config" => config})
      Omunculus.Config.replace(path, Map.put(data, "projects", projects))
    end
  end

  @doc """
  Registers or updates a `[[nodes]]` entry in the registry file at `path`.
  Preserves existing `token` or `token_env` when an update omits both.
  """
  @spec put_node(String.t(), map) :: {:ok, node_entry()} | {:error, term}
  def put_node(path, attrs) when is_map(attrs) do
    dir = Path.dirname(Path.expand(path))

    with {:ok, data} <- Toml.decode_file(path),
         id when is_binary(id) and id != "" <- attrs["id"],
         list when is_list(list) <- Map.get(data, "nodes", []) do
      existing = Enum.find(list, &(Map.get(&1, "id") == id))
      entry = build_node_entry(attrs, existing)

      with {:ok, parsed} <- parse_node(entry, dir) do
        updated =
          if existing do
            Enum.map(list, fn item -> if Map.get(item, "id") == id, do: entry, else: item end)
          else
            list ++ [entry]
          end

        with :ok <- Omunculus.Config.replace(path, Map.put(data, "nodes", updated)) do
          {:ok, parsed}
        end
      end
    else
      nil -> {:error, {:server, :invalid_node, nil}}
      "" -> {:error, {:server, :invalid_node, ""}}
      list when not is_list(list) -> {:error, {:server, :invalid_nodes}}
      {:error, _reason} = error -> error
    end
  end

  @doc """
  Removes the `[[nodes]]` entry with `id` from the registry file at `path`.
  """
  @spec remove_node(String.t(), String.t()) :: :ok | {:error, term}
  def remove_node(path, id) when is_binary(id) and id != "" do
    with {:ok, data} <- Toml.decode_file(path),
         list when is_list(list) <- Map.get(data, "nodes", []) do
      case Enum.split_with(list, &(Map.get(&1, "id") == id)) do
        {[], _rest} ->
          {:error, {:server, :unknown_node, id}}

        {_removed, rest} ->
          updated =
            if rest == [],
              do: Map.delete(data, "nodes"),
              else: Map.put(data, "nodes", rest)

          Omunculus.Config.replace(path, updated)
      end
    else
      list when not is_list(list) -> {:error, {:server, :invalid_nodes}}
      {:error, _reason} = error -> error
    end
  end

  defp build_node_entry(attrs, existing) do
    entry =
      attrs
      |> Map.take(~w(id url socket token_env token))
      |> Enum.reduce(%{}, fn
        {key, val}, acc when is_binary(val) ->
          trimmed = String.trim(val)
          if trimmed == "", do: acc, else: Map.put(acc, key, trimmed)

        _other, acc ->
          acc
      end)

    has_auth? = Map.has_key?(entry, "token") or Map.has_key?(entry, "token_env")

    if not has_auth? and is_map(existing) do
      preserved = Map.take(existing, ~w(token token_env))
      Map.merge(preserved, entry)
    else
      entry
    end
  end

  defp projects(data, dir) when is_map(data) and map_size(data) > 0 do
    Enum.reduce_while(data, {:ok, %{}}, fn {id, project}, {:ok, acc} ->
      with true <- is_binary(id) and id != "",
           true <- is_map(project),
           :ok <- keys(project, ~w(config)),
           path when is_binary(path) and path != "" <- project["config"],
           expanded = Path.expand(path, dir),
           true <- File.regular?(expanded) do
        {:cont, {:ok, Map.put(acc, id, expanded)}}
      else
        _ -> {:halt, {:error, {:server, :invalid_project, id}}}
      end
    end)
  end

  defp projects(data, _dir) when data in [nil, %{}], do: {:ok, %{}}
  defp projects(_, _), do: {:error, {:server, :invalid_table}}

  defp nodes(nil, _dir), do: {:ok, []}
  defp nodes([], _dir), do: {:ok, []}

  defp nodes(list, dir) when is_list(list) do
    list
    |> Enum.reduce_while({:ok, [], MapSet.new()}, fn entry, {:ok, acc, seen} ->
      case parse_node(entry, dir) do
        {:ok, %{id: id} = node} ->
          if MapSet.member?(seen, id) do
            {:halt, {:error, {:server, :duplicate_node, id}}}
          else
            {:cont, {:ok, [node | acc], MapSet.put(seen, id)}}
          end

        {:error, _reason} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, acc, _seen} -> {:ok, Enum.reverse(acc)}
      {:error, _reason} = error -> error
    end
  end

  defp nodes(_, _dir), do: {:error, {:server, :invalid_nodes}}

  defp parse_node(entry, dir) when is_map(entry) do
    id = Map.get(entry, "id")

    with :ok <- keys(entry, ~w(id url socket token_env token)),
         true <- is_binary(id) and id != "",
         {:ok, url, socket} <- node_endpoint(entry, dir),
         {:ok, token_env, token} <- node_token(entry) do
      {:ok, %{id: id, url: url, socket: socket, token_env: token_env, token: token}}
    else
      _ -> {:error, {:server, :invalid_node, id}}
    end
  end

  defp parse_node(_entry, _dir), do: {:error, {:server, :invalid_node, nil}}

  defp node_endpoint(entry, dir) do
    case {Map.fetch(entry, "url"), Map.fetch(entry, "socket")} do
      {{:ok, url}, :error} ->
        if http_url?(url), do: {:ok, url, nil}, else: :error

      {:error, {:ok, socket}} when is_binary(socket) and socket != "" ->
        {:ok, nil, Path.expand(socket, dir)}

      _ ->
        :error
    end
  end

  defp node_token(entry) do
    case {Map.fetch(entry, "token_env"), Map.fetch(entry, "token")} do
      {:error, :error} ->
        {:ok, nil, nil}

      {{:ok, var}, :error} when is_binary(var) ->
        if var =~ ~r/^[A-Za-z_][A-Za-z0-9_]*$/, do: {:ok, var, nil}, else: :error

      {:error, {:ok, token}} when is_binary(token) and token != "" ->
        {:ok, nil, token}

      _ ->
        :error
    end
  end

  defp http_url?(url) when is_binary(url) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        true

      _ ->
        false
    end
  end

  defp http_url?(_url), do: false

  defp keys(data, allowed) when is_map(data) do
    case Map.keys(data) -- allowed do
      [] -> :ok
      [key | _] -> {:error, {:server, :unknown_key, key}}
    end
  end

  defp keys(_, _), do: {:error, {:server, :invalid_table}}

  defp parse_ip(host) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, ip} -> {:ok, ip}
      _ -> {:error, :invalid_host}
    end
  end
end
