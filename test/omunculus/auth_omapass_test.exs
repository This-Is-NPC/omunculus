defmodule Omunculus.AuthOmapassTest do
  use ExUnit.Case, async: false

  alias Omunculus.{Auth, Config, Fixtures}
  alias Omunculus.Tools.Omapass

  setup do
    dir = Fixtures.tmp_dir()
    previous = Application.fetch_env(:omunculus, :omapass_program)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:omunculus, :omapass_program, value)
        :error -> Application.delete_env(:omunculus, :omapass_program)
      end
    end)

    %{dir: dir}
  end

  defp write_fake_omapass(dir, script_body) do
    path = Path.join(dir, "fake-omapass")
    File.write!(path, "#!/bin/sh\n" <> script_body <> "\n")
    File.chmod!(path, 0o755)
    Application.put_env(:omunculus, :omapass_program, path)
    path
  end

  defp load_provider_config(dir, key_toml) do
    Fixtures.write_config(dir, """
    [auth]
    store = ".auth.json"

    [auth.dev]
    kind = "api_key"
    key = #{key_toml}

    [models.fake]
    api = "module"
    module = "Omunculus.Model.Fake"

    [agents.concierge]
    depth = 0
    model = "fake"
    text = "hi"
    """)

    {:ok, config} = Config.load(Fixtures.config_path(dir))
    config
  end

  describe "Omapass.resolve/1" do
    test "resolves account and trims only trailing line endings while preserving interior whitespace",
         %{dir: dir} do
      write_fake_omapass(dir, ~S"""
      if [ "$1" = "get" ] && [ "$2" = "--" ] && [ "$3" = "dev/token" ]; then
        printf '  my secret value  \r\n'
        exit 0
      fi
      exit 1
      """)

      assert {:ok, "  my secret value  "} = Omapass.resolve("dev/token")
    end

    test "returns :empty when command outputs nothing or only newlines", %{dir: dir} do
      write_fake_omapass(dir, ~S"""
      printf '\n'
      exit 0
      """)

      assert {:error, {:omapass, :empty}} = Omapass.resolve("dev/empty")
      assert {:error, {:omapass, :empty}} = Omapass.resolve("")
    end

    test "returns :not_installed when binary is missing", %{dir: dir} do
      Application.put_env(:omunculus, :omapass_program, Path.join(dir, "does-not-exist"))
      assert {:error, {:omapass, :not_installed}} = Omapass.resolve("dev/token")

      Application.put_env(:omunculus, :omapass_program, false)
      assert {:error, {:omapass, :not_installed}} = Omapass.resolve("dev/token")
    end

    test "returns {:exit, status} on non-zero exit", %{dir: dir} do
      write_fake_omapass(dir, "exit 42")
      assert {:error, {:omapass, {:exit, 42}}} = Omapass.resolve("dev/missing")
    end
  end

  describe "Auth.credential/2 with omapass://" do
    test "resolves omapass://account natively", %{dir: dir} do
      write_fake_omapass(dir, ~S"""
      if [ "$1" = "get" ] && [ "$2" = "--" ] && [ "$3" = "dev/token" ]; then
        printf 'super-secret-token\n'
        exit 0
      fi
      exit 3
      """)

      config = load_provider_config(dir, ~s("omapass://dev/token"))

      assert {:ok, %{access: "super-secret-token", expires_at: nil}} =
               Auth.credential(config, "dev")
    end

    test "returns :not_installed when omapass is missing", %{dir: dir} do
      Application.put_env(:omunculus, :omapass_program, false)
      config = load_provider_config(dir, ~s("omapass://dev/token"))

      assert {:error, {:omapass, :not_installed}} = Auth.credential(config, "dev")
    end

    test "returns {:exit, status} when omapass fails", %{dir: dir} do
      write_fake_omapass(dir, "exit 7")
      config = load_provider_config(dir, ~s("omapass://dev/token"))

      assert {:error, {:omapass, {:exit, 7}}} = Auth.credential(config, "dev")
    end

    test "keeps legacy !omapass command syntax working", %{dir: dir} do
      prog =
        write_fake_omapass(dir, ~S"""
        if [ "$1" = "get" ] && [ "$2" = "--" ] && [ "$3" = "dev/legacy" ]; then
          printf 'legacy-secret\n'
          exit 0
        fi
        exit 1
        """)

      config = load_provider_config(dir, ~s("!#{prog} get -- dev/legacy"))

      assert {:ok, %{access: "legacy-secret", expires_at: nil}} =
               Auth.credential(config, "dev")
    end
  end
end
