defmodule Omunculus.Tools.SshKey do
  @moduledoc """
  Builtin `ssh_key` tool: safe SSH key management that lists public keys and
  generates new Ed25519 keypairs without ever reading or returning private key
  bytes, and without ever overwriting existing keys.
  """

  alias Omunculus.Tools.{Args, Out}

  @name_pattern ~r/^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$/

  @spec run(map) :: map
  def run(%{args: args}) when is_map(args) do
    ssh_dir = resolve_ssh_dir(args)

    case args["action"] do
      "list" -> list(ssh_dir)
      "generate" -> generate(ssh_dir, args)
      _ -> Out.fail("action must be list or generate")
    end
  end

  def run(_input), do: Out.fail("args required")

  defp resolve_ssh_dir(args) do
    (Args.present(args, "ssh_dir") || "~/.ssh")
    |> Path.expand()
  end

  defp list(ssh_dir) do
    if File.dir?(ssh_dir) do
      keys =
        ssh_dir
        |> Path.join("*.pub")
        |> Path.wildcard()
        |> Enum.filter(&File.regular?/1)
        |> Enum.sort()
        |> Enum.flat_map(&read_public_key_entry/1)

      Out.ok(Jason.encode!(keys))
    else
      Out.ok(Jason.encode!([]))
    end
  end

  defp generate(ssh_dir, args) do
    with {:ok, name} <- fetch_name(args),
         comment = Args.present(args, "comment") || "omunculus-central",
         key_path = Path.join(ssh_dir, name),
         pub_path = key_path <> ".pub",
         :ok <- ensure_absent(key_path, pub_path, name),
         {:ok, keygen} <- find_ssh_keygen(),
         :ok <- ensure_ssh_dir(ssh_dir),
         :ok <- run_keygen(keygen, key_path, comment),
         :ok <- set_permissions(key_path, pub_path),
         {:ok, public_key} <- read_public_key(pub_path) do
      Out.ok(
        Jason.encode!(%{
          name: name,
          key_path: key_path,
          public_key_path: pub_path,
          public_key: public_key,
          fingerprint: fingerprint(pub_path)
        })
      )
    else
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail(inspect(reason))
    end
  end

  defp fetch_name(args) do
    with {:ok, name} <- Args.fetch(args, "name") do
      cond do
        not Regex.match?(@name_pattern, name) ->
          {:error, "name must match ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}$"}

        String.contains?(name, "..") or String.ends_with?(name, ".pub") ->
          {:error, "invalid SSH key name: #{name}"}

        true ->
          {:ok, name}
      end
    end
  end

  defp ensure_absent(key_path, pub_path, name) do
    if File.exists?(key_path) or File.exists?(pub_path) do
      {:error, "SSH key #{name} already exists; refusing to overwrite"}
    else
      :ok
    end
  end

  defp find_ssh_keygen do
    case System.find_executable("ssh-keygen") do
      nil -> {:error, "ssh-keygen executable not found"}
      path -> {:ok, path}
    end
  end

  defp ensure_ssh_dir(ssh_dir) do
    with :ok <- File.mkdir_p(ssh_dir),
         :ok <- File.chmod(ssh_dir, 0o700) do
      :ok
    else
      {:error, reason} ->
        {:error, "cannot prepare #{ssh_dir}: #{:file.format_error(reason)}"}
    end
  end

  defp run_keygen(keygen, key_path, comment) do
    case System.cmd(
           keygen,
           ["-t", "ed25519", "-N", "", "-C", comment, "-f", key_path, "-q"],
           stderr_to_stdout: true
         ) do
      {_out, 0} -> :ok
      {out, status} -> {:error, "ssh-keygen failed (exit #{status}): #{String.trim(out)}"}
    end
  end

  defp set_permissions(key_path, pub_path) do
    with :ok <- File.chmod(key_path, 0o600),
         :ok <- File.chmod(pub_path, 0o644) do
      :ok
    else
      {:error, reason} ->
        {:error, "cannot set permissions on generated key: #{:file.format_error(reason)}"}
    end
  end

  defp read_public_key_entry(pub_path) do
    case read_public_key(pub_path) do
      {:ok, public_key} ->
        name = pub_path |> Path.basename() |> String.replace_suffix(".pub", "")

        [
          %{
            name: name,
            public_key_path: pub_path,
            public_key: public_key,
            fingerprint: fingerprint(pub_path)
          }
        ]

      {:error, _reason} ->
        []
    end
  end

  defp read_public_key(pub_path) do
    case File.read(pub_path) do
      {:ok, content} -> {:ok, String.trim(content)}
      {:error, reason} -> {:error, "cannot read #{pub_path}: #{:file.format_error(reason)}"}
    end
  end

  defp fingerprint(pub_path) do
    case System.find_executable("ssh-keygen") do
      nil ->
        nil

      keygen ->
        case System.cmd(keygen, ["-lf", pub_path], stderr_to_stdout: true) do
          {output, 0} -> String.trim(output)
          {_output, _status} -> nil
        end
    end
  end
end
