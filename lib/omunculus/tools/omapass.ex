defmodule Omunculus.Tools.Omapass do
  @moduledoc """
  Builtin `omapass` tool: what a client needs to take a provider's key
  from omapass, the optional Omarchy password plugin over gnome-keyring.
  Prints `installed`; once it is, `program`, the path a `!` key runs, and
  `accounts`, each password it keeps (`account`, `folder`) but not its
  Nostr keys and never a secret; and `error` when it could not list them.
  The program is `omapass` on `PATH`, or where Omarchy installs the
  plugin under `HOME`. It runs in the harness's process, as a `!` key does: the
  keyring answers only outside the sandbox.
  """

  alias Omunculus.Tools.Out

  @plugin ".config/omarchy/plugins/io.github.this-is-npc.omapass/bin/omapass"

  @spec run(map) :: map
  def run(_input) do
    case program() do
      nil ->
        Out.ok(Jason.encode!(%{installed: false}))

      program ->
        Out.ok(Jason.encode!(Map.merge(%{installed: true, program: program}, list(program))))
    end
  end

  @doc """
  Resolves `account` from `omapass` outside the sandbox, trimming only trailing
  line endings (`\\r\\n` / `\\n`) and preserving interior whitespace.
  """
  @spec resolve(String.t()) :: {:ok, String.t()} | {:error, term()}
  def resolve(account) when is_binary(account) and account != "" do
    case program() do
      nil ->
        {:error, {:omapass, :not_installed}}

      prog ->
        case System.cmd(prog, ["get", "--", account]) do
          {output, 0} ->
            secret = String.replace(output, ~r/(?:\r\n|\n)+\z/, "")

            if secret == "" do
              {:error, {:omapass, :empty}}
            else
              {:ok, secret}
            end

          {_output, status} ->
            {:error, {:omapass, {:exit, status}}}
        end
    end
  rescue
    e in ErlangError ->
      case e.original do
        :enoent -> {:error, {:omapass, :not_installed}}
        other -> {:error, {:omapass, {:exec, other}}}
      end
  end

  def resolve(_account), do: {:error, {:omapass, :empty}}

  defp program do
    case Application.fetch_env(:omunculus, :omapass_program) do
      {:ok, nil} ->
        detect_program()

      {:ok, path} when is_binary(path) and path != "" ->
        if File.regular?(path), do: path, else: nil

      {:ok, _other} ->
        nil

      :error ->
        detect_program()
    end
  end

  defp detect_program do
    plugin = System.get_env("HOME") && Path.join(System.get_env("HOME"), @plugin)
    System.find_executable("omapass") || if(plugin && File.regular?(plugin), do: plugin)
  end

  defp list(program) do
    case System.cmd(program, ["list", "--json"]) do
      {output, 0} ->
        case Jason.decode(output) do
          {:ok, items} when is_list(items) -> %{accounts: accounts(items)}
          _invalid -> %{accounts: [], error: "omapass list printed no JSON list"}
        end

      {_output, status} ->
        %{accounts: [], error: "omapass list exited with #{status}"}
    end
  end

  defp accounts(items) do
    for %{"account" => account} = item <- items, item["kind"] in [nil, ""] do
      %{account: account, folder: item["folder"] || ""}
    end
    |> Enum.sort_by(& &1.account)
  end
end
