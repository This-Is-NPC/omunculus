defmodule Omunculus.Config.Packs do
  @moduledoc """
  The teams a config imports with `[[packs]]`, each a table naming the
  pack's folder (`path`, relative to the config's directory), the model of
  the config each of its roles runs on (`models`), the `[auth]` provider
  of the config each provider it names stands for (`auth`) and, optionally,
  how many depths below its own the team works (`depth`): every agent and
  depth layer of the pack moves down that many.

  A pack is a folder with a `pack.toml`: `[pack]` gives its `name`, its
  `version`, a one-line `description` and the least `omunculus` it runs on
  (a version requirement such as `\">= 0.3.0\"`; one the running version
  does not meet is refused), which `header/1` needs to export it, its
  `roles`, the `auth` providers its secrets name and, in `[pack.requires]`,
  each tool it uses that it does not bring with where to get it, and it may hold
  `[agents.<name>]`, each on one of its roles, `[workflows.<name>]`,
  `[secrets.<tool>]`, `[[mcp.servers]]`, `[policy.depth.<n>]` and
  `[jobs.<name>]`, the templates of the jobs it makes when imported
  (`Omunculus.Jobs.Templates`, not laid into the config). Beside it,
  `tools/` and `skills/` are its tools and skills, `workspace/` the files a
  workspace of the team starts with and `environment/` what the team needs
  on the machine; the last two are not configuration.

  `expand/2` lays every pack under the config's own tables before they are
  parsed: an item of a pack is added, and an item of the config with its
  name overrides it key by key — a permanent grant written to the config, a
  model changed; two packs with an item of one name are refused, but for a
  depth layer, where the workflows each requires add up. Roles
  become the models and providers the config maps them to, an MCP server's
  command and an agent's image are found from the pack's folder, and a pack's `tools/` and
  `skills/` come before the config's own paths, so the config's tools and
  skills win too. `expand/2` also returns, by pack, the tools each
  requires, which `lacking/2` checks against the config's catalog.
  """

  @pack_keys ~w(pack agents workflows secrets mcp policy jobs)
  @import_keys ~w(path models auth depth)

  @spec expand(map, String.t()) ::
          {:ok, map, %{String.t() => %{String.t() => String.t()}}} | {:error, term}
  def expand(data, config_dir) do
    {packs, data} = Map.pop(data, "packs", [])

    if is_list(packs) do
      Enum.reduce_while(packs, {:ok, data, %{}, %{}}, fn entry, {:ok, data, owners, required} ->
        with {:ok, dir, pack} <- load(entry, config_dir),
             {:ok, name} <- name(pack),
             {:ok, pack} <- shift(name, pack, depth(entry)),
             {:ok, pack} <- bind(name, pack, entry, dir),
             {:ok, data, owners} <- lay(name, pack, data, owners) do
          required = Map.put(required, name, requires(pack.pack))
          {:cont, {:ok, paths(data, dir), owners, required}}
        else
          {:error, reason} -> {:halt, {:error, {:packs, reason}}}
        end
      end)
      |> case do
        {:ok, data, _owners, required} -> {:ok, data, required}
        error -> error
      end
    else
      {:error, {:packs, {:invalid, :list}}}
    end
  end

  @doc """
  The first pack of `required` (as `expand/2` returns it) that requires a
  tool `names` lacks, with each tool it lacks and where to get it, or `:ok`.
  """
  @spec lacking(%{String.t() => %{String.t() => String.t()}}, [String.t()]) ::
          :ok | {:error, {:packs, {String.t(), :requires, %{String.t() => String.t()}}}}
  def lacking(required, names) do
    Enum.find_value(Enum.sort(required), :ok, fn {name, tools} ->
      case Map.drop(tools, names) do
        lacked when map_size(lacked) == 0 -> nil
        lacked -> {:error, {:packs, {name, :requires, lacked}}}
      end
    end)
  end

  @doc "The pack in `dir`, as its `pack.toml` writes it."
  @spec read(String.t()) :: {:ok, map} | {:error, term}
  def read(dir) do
    file = Path.join(dir, "pack.toml")

    with true <- File.regular?(file) || {:error, {:no_pack, dir}},
         {:ok, pack} <- Toml.decode_file(file),
         [] <- Map.keys(pack) -- @pack_keys,
         {:ok, name} <- name(pack),
         :ok <- compatible(name, get_in(pack, ["pack", "omunculus"])),
         true <- requires?(pack) || {:error, {name, :requires, :invalid}} do
      {:ok, pack}
    else
      [key | _] -> {:error, {:unknown_key, key}}
      {:error, _reason} = error -> error
    end
  end

  @doc """
  The header of `pack` an `.omupack` carries: `name`, a semver `version`, a
  one-line `description` and the `omunculus` requirement, each as text.
  """
  @spec header(map) :: {:ok, %{String.t() => String.t()}} | {:error, term}
  def header(pack) do
    table = Map.get(pack, "pack", %{})
    name = table["name"]

    Enum.reduce_while(~w(name version description omunculus), {:ok, %{}}, fn key, {:ok, acc} ->
      value = table[key]

      if valid?(key, value),
        do: {:cont, {:ok, Map.put(acc, key, value)}},
        else: {:halt, {:error, {name || "(unnamed)", :header, key}}}
    end)
  end

  # A name is a folder's: letters, digits, dots, dashes and underscores.
  defp valid?(_key, value) when not is_binary(value), do: false
  defp valid?("name", value), do: value =~ ~r/^[A-Za-z0-9][A-Za-z0-9._-]*$/
  defp valid?("version", value), do: match?({:ok, _}, Version.parse(value))
  defp valid?("description", value), do: value != "" and not String.contains?(value, "\n")
  defp valid?("omunculus", value), do: match?({:ok, _}, Version.parse_requirement(value))

  @doc "`:ok` when the running omunculus meets `requirement`, which a pack without one always does."
  @spec compatible(String.t(), String.t() | nil) :: :ok | {:error, term}
  def compatible(_name, nil), do: :ok

  def compatible(name, requirement) when is_binary(requirement) do
    running = Omunculus.Tools.Version.current()

    case Version.parse_requirement(requirement) do
      {:ok, parsed} ->
        if Version.match?(running, parsed),
          do: :ok,
          else: {:error, {name, :omunculus, {requirement, running}}}

      :error ->
        {:error, {name, :header, "omunculus"}}
    end
  end

  def compatible(name, _requirement), do: {:error, {name, :header, "omunculus"}}

  @doc """
  `entries` (`[[packs]]` tables) without the one that imports the pack of
  `entry` again: from the same folder or under the same name.
  """
  @spec without([map], map, String.t()) :: [map]
  def without(entries, entry, config_dir) do
    folder = Path.expand(entry["path"] || "", config_dir)

    name =
      case load(entry, config_dir) do
        {:ok, _folder, pack} -> pack["pack"]["name"]
        {:error, _reason} -> nil
      end

    Enum.reject(entries, fn other ->
      Path.expand(other["path"] || "", config_dir) == folder or
        (name != nil and
           match?({:ok, _, %{"pack" => %{"name" => ^name}}}, load(other, config_dir)))
    end)
  end

  defp requires(pack), do: get_in(pack, ["pack", "requires"]) || %{}

  # `[pack.requires]`: each tool's name, and where to get it, as text.
  defp requires?(pack) do
    case requires(pack) do
      %{} = tools -> Enum.all?(tools, fn {_tool, where} -> is_binary(where) and where != "" end)
      _other -> false
    end
  end

  @doc "The depth a `[[packs]]` entry lays its team at: its `depth`, 0 without one."
  @spec depth(map) :: term
  def depth(entry), do: Map.get(entry, "depth", 0)

  @doc "The folder and the pack a `[[packs]]` entry imports, relative to `config_dir`."
  @spec load(map, String.t()) :: {:ok, String.t(), map} | {:error, term}
  def load(%{"path" => path} = entry, config_dir) when is_binary(path) and path != "" do
    dir = Path.expand(path, config_dir)

    case Map.keys(entry) -- @import_keys do
      [] -> with {:ok, pack} <- read(dir), do: {:ok, dir, pack}
      [key | _] -> {:error, {:unknown_key, key}}
    end
  end

  def load(_entry, _config_dir), do: {:error, {:invalid, :path}}

  defp name(%{"pack" => %{"name" => name}}) when is_binary(name) and name != "", do: {:ok, name}
  defp name(_pack), do: {:error, {:invalid, :name}}

  # The team below its own depths: each agent's depth and each depth layer.
  defp shift(_name, pack, 0), do: {:ok, pack}

  defp shift(name, pack, by) when is_integer(by) and by > 0 do
    agents =
      Map.new(Map.get(pack, "agents", %{}), fn {agent, table} ->
        {agent, Map.update(table, "depth", nil, &(is_integer(&1) && &1 + by))}
      end)

    depths =
      Enum.reduce_while(get_in(pack, ["policy", "depth"]) || %{}, {:ok, %{}}, fn {n, layer},
                                                                                 {:ok, acc} ->
        case Integer.parse(n) do
          {depth, ""} -> {:cont, {:ok, Map.put(acc, Integer.to_string(depth + by), layer)}}
          _invalid -> {:halt, {:error, {name, :policy, {:invalid, :depth}}}}
        end
      end)

    with {:ok, depths} <- depths do
      pack = Map.put(pack, "agents", agents)

      {:ok, if(depths == %{}, do: pack, else: put_in(pack, ["policy", "depth"], depths))}
    end
  end

  defp shift(name, _pack, _by), do: {:error, {name, :depth, :invalid}}

  # Each role becomes the config's model for it, each provider the config's.
  defp bind(name, pack, entry, dir) do
    roles = get_in(pack, ["pack", "roles"]) || []
    providers = get_in(pack, ["pack", "auth"]) || []
    models = Map.get(entry, "models", %{})
    auth = Map.get(entry, "auth", %{})

    with :ok <- covers(name, :models, roles, models),
         :ok <- covers(name, :auth, providers, auth),
         {:ok, agents} <- roles(name, Map.get(pack, "agents", %{}), models, auth, dir),
         {:ok, secrets} <- providers(name, Map.get(pack, "secrets", %{}), auth),
         {:ok, servers} <- server_secrets(name, get_in(pack, ["mcp", "servers"]) || [], auth) do
      servers = Enum.map(servers, &found_command(&1, dir))
      {:ok, %{agents: agents, secrets: secrets, servers: servers, pack: pack}}
    end
  end

  defp covers(name, kind, declared, mapped) when is_map(mapped) do
    case {declared -- Map.keys(mapped), Map.keys(mapped) -- declared} do
      {[], []} -> :ok
      {[missing | _], _} -> {:error, {name, kind, {:unmapped, missing}}}
      {[], [extra | _]} -> {:error, {name, kind, {:unknown, extra}}}
    end
  end

  defp covers(name, kind, _declared, _mapped), do: {:error, {name, kind, :not_a_table}}

  # Each agent on the model its role is bound to, its image found in the pack's folder.
  defp roles(name, agents, models, auth, dir) do
    Enum.reduce_while(agents, {:ok, %{}}, fn {agent, table}, {:ok, acc} ->
      case Map.fetch(models, Map.get(table, "model")) do
        {:ok, model} ->
          table = table |> Map.put("model", model) |> found_image(dir)

          case remap_agent_mcp_secrets(table, auth) do
            {:ok, updated} -> {:cont, {:ok, Map.put(acc, agent, updated)}}
            :error -> {:halt, {:error, {name, :agents, {:no_provider, agent}}}}
          end

        :error ->
          {:halt, {:error, {name, :agents, {:no_role, agent}}}}
      end
    end)
  end

  defp remap_agent_mcp_secrets(%{"mcp_secrets" => mcp_secrets} = table, auth)
       when is_map(mcp_secrets) do
    Enum.reduce_while(mcp_secrets, {:ok, %{}}, fn
      {server_name, binding}, {:ok, acc} when is_map(binding) ->
        case mapped(binding, auth) do
          {:ok, resolved} -> {:cont, {:ok, Map.put(acc, server_name, resolved)}}
          :error -> {:halt, :error}
        end

      _, _ ->
        {:halt, :error}
    end)
    |> case do
      {:ok, resolved} -> {:ok, Map.put(table, "mcp_secrets", resolved)}
      :error -> :error
    end
  end

  defp remap_agent_mcp_secrets(table, _auth), do: {:ok, table}

  defp found_image(%{"image" => image} = table, dir) when is_binary(image) and image != "",
    do: Map.put(table, "image", Path.expand(image, dir))

  defp found_image(table, _dir), do: table

  defp providers(name, secrets, auth) do
    Enum.reduce_while(secrets, {:ok, %{}}, fn {tool, table}, {:ok, acc} ->
      case mapped(table, auth) do
        {:ok, table} -> {:cont, {:ok, Map.put(acc, tool, table)}}
        :error -> {:halt, {:error, {name, :secrets, {:no_provider, tool}}}}
      end
    end)
  end

  defp server_secrets(name, servers, auth) do
    Enum.reduce_while(servers, {:ok, []}, fn server, {:ok, acc} ->
      case mapped(Map.get(server, "secrets", %{}), auth) do
        {:ok, secrets} when secrets == %{} -> {:cont, {:ok, acc ++ [server]}}
        {:ok, secrets} -> {:cont, {:ok, acc ++ [Map.put(server, "secrets", secrets)]}}
        :error -> {:halt, {:error, {name, :mcp, {:no_provider, server["name"]}}}}
      end
    end)
  end

  defp found_command(%{"command" => [program | args]} = server, dir) when is_binary(program) do
    if String.contains?(program, "/"),
      do: Map.put(server, "command", [Path.expand(program, dir) | args]),
      else: server
  end

  defp found_command(server, _dir), do: server

  defp mapped(table, auth) do
    Enum.reduce_while(table, {:ok, %{}}, fn {secret, provider}, {:ok, acc} ->
      case Map.fetch(auth, provider) do
        {:ok, local} -> {:cont, {:ok, Map.put(acc, secret, local)}}
        :error -> {:halt, :error}
      end
    end)
  end

  # The pack's items under the config's: the config's of a name overrides
  # them key by key; two packs' of a name are refused, but depth layers.
  defp lay(name, bound, data, owners) do
    tables = [
      {["agents"], bound.agents},
      {["workflows"], Map.get(bound.pack, "workflows", %{})},
      {["secrets"], bound.secrets},
      {["policy", "depth"], get_in(bound.pack, ["policy", "depth"]) || %{}}
    ]

    with :ok <- only_policy_keys(name, Map.get(bound.pack, "policy", %{})),
         {:ok, data, owners} <- lay_tables(name, tables, data, owners),
         {:ok, data} <- lay_policy_scalars(name, Map.get(bound.pack, "policy", %{}), data) do
      lay_servers(name, bound.servers, data, owners)
    end
  end

  @policy_scalar_keys ~w(reply_before_done)

  defp only_policy_keys(name, policy) do
    case Map.keys(policy) -- ["depth" | @policy_scalar_keys] do
      [] -> :ok
      [key | _] -> {:error, {name, :policy, {:unknown_key, key}}}
    end
  end

  # Scalar policy keys the config may override key by key: a value already
  # set in the config wins, so a local choice is not overwritten by a pack.
  defp lay_policy_scalars(_name, policy, data) do
    scalars = Map.take(policy, @policy_scalar_keys)

    if scalars == %{} do
      {:ok, data}
    else
      config_policy = Map.get(data, "policy", %{})
      merged = Map.merge(scalars, config_policy)
      {:ok, Map.put(data, "policy", merged)}
    end
  end

  defp lay_tables(name, tables, data, owners) do
    Enum.reduce_while(tables, {:ok, data, owners}, fn {path, items}, {:ok, data, owners} ->
      local = get_in(data, path) || %{}

      Enum.reduce_while(items, {:ok, local, owners}, fn {key, item}, {:ok, merged, owners} ->
        owner = Map.get(owners, {path, key})

        cond do
          owner && path == ["policy", "depth"] ->
            {:cont, {:ok, Map.put(merged, key, depth_layer(merged[key], item)), owners}}

          owner ->
            {:halt, {:error, {name, :conflict, {Enum.join(path, "."), key, owner}}}}

          true ->
            item = overridden(item, Map.get(local, key, %{}))
            {:cont, {:ok, Map.put(merged, key, item), Map.put(owners, {path, key}, name)}}
        end
      end)
      |> case do
        {:ok, merged, owners} -> {:cont, {:ok, put(data, path, merged), owners}}
        error -> {:halt, error}
      end
    end)
  end

  # A depth layer two teams share: the workflows each requires there add
  # up, as a work there goes through one of them; any other key is the
  # first's.
  defp depth_layer(layer, item) do
    workflows = Enum.uniq(Map.get(layer, "workflows", []) ++ Map.get(item, "workflows", []))
    layer = Map.merge(item, layer)
    if workflows == [], do: layer, else: Map.put(layer, "workflows", workflows)
  end

  # `granted` is the config's name for tools added to a layer: written over
  # a pack's layer, the grants join the pack's tools.
  defp overridden(%{"tools" => tools} = item, %{"granted" => granted} = local)
       when is_list(tools) and is_list(granted) do
    item
    |> Map.merge(Map.delete(local, "granted"))
    |> Map.put("tools", Enum.uniq(tools ++ granted))
  end

  defp overridden(item, local), do: Map.merge(item, local)

  defp lay_servers(name, servers, data, owners) do
    local = get_in(data, ["mcp", "servers"]) || []
    names = MapSet.new(local, & &1["name"])

    Enum.reduce_while(servers, {:ok, local, owners}, fn server, {:ok, merged, owners} ->
      key = {["mcp", "servers"], server["name"]}

      cond do
        owner = Map.get(owners, key) ->
          {:halt, {:error, {name, :conflict, {"mcp.servers", server["name"], owner}}}}

        MapSet.member?(names, server["name"]) ->
          {:cont, {:ok, merged, owners}}

        true ->
          {:cont, {:ok, merged ++ [server], Map.put(owners, key, name)}}
      end
    end)
    |> case do
      {:ok, [], owners} -> {:ok, data, owners}
      {:ok, merged, owners} -> {:ok, put(data, ["mcp", "servers"], merged), owners}
      error -> error
    end
  end

  defp put(data, [key], value), do: Map.put(data, key, value)

  defp put(data, [key | rest], value),
    do: Map.put(data, key, put(Map.get(data, key, %{}), rest, value))

  # The pack's tools and skills before the config's own.
  defp paths(data, dir) do
    Enum.reduce([{"tools", "tools"}, {"skills", "skills"}], data, fn {table, folder}, data ->
      found = Path.join(dir, folder)

      if File.dir?(found) do
        Map.update(data, table, %{"paths" => [found]}, fn table ->
          Map.update(table, "paths", [found], &[found | &1])
        end)
      else
        data
      end
    end)
  end
end
