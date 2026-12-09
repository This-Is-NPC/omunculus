defmodule Omunculus.Server.NodesApiTest do
  use ExUnit.Case, async: false

  alias Omunculus.{CLI, Config, Fixtures, Server}
  alias Omunculus.Server.Socket

  @access """
  [access]
  creator_role = "participant"
  bootstrap_role = "admin"

  [access.roles.admin]
  scope = "project"
  capabilities = ["project.manage_access", "project.manage_config", "conversation.create", "conversation.read"]

  [access.roles.participant]
  scope = "conversation"
  capabilities = ["conversation.read", "conversation.send", "conversation.comment", "conversation.reply", "conversation.manage_access"]
  """

  defp free_port do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(socket)
    :gen_tcp.close(socket)
    port
  end

  defp jwt(key, subject) do
    claims = %{
      "iss" => "test",
      "aud" => "omunculus",
      "sub" => subject,
      "exp" => System.system_time(:second) + 300
    }

    key |> JOSE.JWT.sign(%{"alg" => "RS256"}, claims) |> JOSE.JWS.compact() |> elem(1)
  end

  test "POST and DELETE /v1/nodes manage same-host and remote nodes on the local socket only" do
    dir = Fixtures.tmp_dir()
    Fixtures.install_default(dir)
    project_path = Fixtures.config_path(dir)
    File.write!(project_path, File.read!(project_path) <> "\n" <> @access)

    assert {:ok, "access bootstrapped"} =
             CLI.run(
               [
                 "--config",
                 project_path,
                 "access",
                 "bootstrap",
                 "--issuer",
                 "test",
                 "--subject",
                 "admin"
               ],
               dir
             )

    private_key = JOSE.JWK.generate_key({:rsa, 2048})
    {_fields, public_pem} = JOSE.JWK.to_pem(JOSE.JWK.to_public(private_key))
    File.write!(Path.join(dir, "public.pem"), public_pem)

    port = free_port()
    server_path = Path.join(dir, "server.toml")

    File.write!(server_path, """
    [server]
    host = "127.0.0.1"
    port = #{port}
    max_concurrent = 4
    max_queue = 64
    queue_timeout_ms = 30000
    max_connections = 4

    [auth]
    issuer = "test"
    audience = "omunculus"
    algorithm = "RS256"
    public_key = "public.pem"

    [projects.alpha]
    config = "omunculus.toml"
    """)

    {:ok, server} = Server.start_link(server_path)

    on_exit(fn ->
      try do
        if Process.alive?(server), do: Supervisor.stop(server)
      catch
        :exit, _ -> :ok
      end
    end)

    {:ok, cfg} = Config.load(project_path)
    local_socket = Socket.path(cfg.store.path)
    admin_headers = [{"authorization", "Bearer " <> jwt(private_key, "admin")}]

    # TCP HTTP must refuse node mutations (local-socket only)
    assert Req.post!(
             "http://127.0.0.1:#{port}/v1/nodes",
             headers: admin_headers,
             json: %{id: "tcp-forbidden", url: "https://remote.example.test"},
             retry: false
           ).status == 404

    # Register a same-host secondary socket node
    res_sock =
      Req.post!(
        "http://localhost/v1/nodes",
        unix_socket: local_socket,
        json: %{id: "local-worker", socket: "worker.sock"},
        retry: false
      )

    assert res_sock.status == 201
    assert res_sock.body["id"] == "local-worker"
    assert res_sock.body["kind"] == "socket"
    assert String.ends_with?(res_sock.body["socket"], "worker.sock")

    # Register a remote HTTP node with a token (redacted on response)
    res_http =
      Req.post!(
        "http://localhost/v1/nodes",
        unix_socket: local_socket,
        json: %{
          id: "gpu-remote",
          url: "https://gpu.example.test",
          token: "secret-node-token"
        },
        retry: false
      )

    assert res_http.status == 201
    assert res_http.body["auth_configured"] == true
    refute inspect(res_http.body) =~ "secret-node-token"

    # Update URL on gpu-remote without passing token -> preserves token
    res_upd =
      Req.post!(
        "http://localhost/v1/nodes",
        unix_socket: local_socket,
        json: %{id: "gpu-remote", url: "https://gpu-2.example.test"},
        retry: false
      )

    assert res_upd.status == 201
    assert res_upd.body["url"] == "https://gpu-2.example.test"
    assert res_upd.body["auth_configured"] == true

    # Both local socket and TCP HTTP GET /v1/nodes reflect updates immediately
    tcp_list =
      Req.get!("http://127.0.0.1:#{port}/v1/nodes", headers: admin_headers, retry: false)

    assert tcp_list.status == 200
    assert Enum.map(tcp_list.body["items"], & &1["id"]) == ["local-worker", "gpu-remote"]
    refute Jason.encode!(tcp_list.body) =~ "secret-node-token"

    # Delete a node via local socket
    assert Req.delete!(
             "http://localhost/v1/nodes/local-worker",
             unix_socket: local_socket,
             retry: false
           ).status == 200

    assert Req.delete!(
             "http://localhost/v1/nodes/local-worker",
             unix_socket: local_socket,
             retry: false
           ).status == 404

    after_list = Req.get!("http://localhost/v1/nodes", unix_socket: local_socket, retry: false)
    assert Enum.map(after_list.body["items"], & &1["id"]) == ["gpu-remote"]
  end
end
