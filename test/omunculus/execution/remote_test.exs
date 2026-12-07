defmodule Omunculus.Execution.RemoteTest do
  use ExUnit.Case, async: false

  import Plug.Conn

  alias Omunculus.{Errors, Execution}
  alias Omunculus.Execution.{Bubblewrap, Command, Policy, Remote}
  alias Omunculus.ExecutionPolicyFixtures

  defmodule Stub do
    @behaviour Plug

    def init(opts), do: opts

    def call(conn, opts) do
      expected_token = Keyword.fetch!(opts, :token)
      recorder = Keyword.fetch!(opts, :recorder)

      case {conn.method, conn.request_path} do
        {"POST", "/v1/exec"} ->
          {:ok, raw_body, conn} = read_body(conn)
          auth = get_req_header(conn, "authorization")

          if auth != ["Bearer " <> expected_token] do
            send_resp(conn, 401, "unauthorized")
          else
            body = Jason.decode!(raw_body)
            Agent.update(recorder, &[%{headers: conn.req_headers, body: body} | &1])
            handle_exec(conn, body, opts)
          end

        _ ->
          send_resp(conn, 404, "not found")
      end
    end

    defp handle_exec(conn, %{"command" => "/usr/bin/echo"} = body, _opts) do
      stdout = Enum.join(body["args"] || [], " ") <> body["stdin"]

      conn
      |> put_resp_content_type("application/json")
      |> send_resp(200, Jason.encode!(%{"stdout" => stdout, "stderr" => "info\n", "status" => 0}))
    end

    defp handle_exec(conn, %{"command" => "/usr/bin/stream"}, _opts) do
      conn =
        conn
        |> put_resp_content_type("application/x-ndjson")
        |> send_chunked(200)

      events = [
        %{"type" => "stdout", "data" => "chunk-1\n"},
        %{"type" => "stderr", "data" => "warn-1\n"},
        %{"type" => "stdout", "data" => "chunk-2\n"},
        %{"type" => "stderr", "data" => "warn-2\n"},
        %{"type" => "exit", "status" => 0}
      ]

      Enum.reduce_while(events, conn, fn event, acc ->
        case chunk(acc, Jason.encode!(event) <> "\n") do
          {:ok, next} -> {:cont, next}
          {:error, _reason} -> {:halt, acc}
        end
      end)
    end

    defp handle_exec(conn, %{"command" => "/usr/bin/fail"}, _opts) do
      conn
      |> put_resp_content_type("application/json")
      |> send_resp(
        200,
        Jason.encode!(%{"stdout" => "partial\n", "stderr" => "boom\n", "status" => 42})
      )
    end

    defp handle_exec(conn, %{"command" => "/usr/bin/error503"}, _opts) do
      send_resp(conn, 503, "worker overloaded")
    end

    defp handle_exec(conn, %{"command" => "/usr/bin/slow"} = body, opts) do
      if notify = Keyword.get(opts, :notify) do
        case Agent.get(notify, & &1) do
          pid when is_pid(pid) -> send(pid, :slow_request_started)
          _ -> :ok
        end
      end

      delay_ms =
        case body["args"] do
          [ms] -> String.to_integer(ms)
          _ -> 500
        end

      Process.sleep(delay_ms)

      conn
      |> put_resp_content_type("application/json")
      |> send_resp(200, Jason.encode!(%{"stdout" => "done\n", "status" => 0}))
    end

    defp handle_exec(conn, _body, _opts) do
      send_resp(conn, 400, "unsupported command")
    end
  end

  setup do
    {:ok, recorder} = Agent.start_link(fn -> [] end)
    {:ok, notify} = Agent.start_link(fn -> nil end)
    token = "test-remote-token"

    server =
      start_supervised!(
        {Bandit,
         plug: {Stub, token: token, recorder: recorder, notify: notify},
         port: 0,
         ip: :loopback,
         startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

    previous_app_env = Application.get_env(:omunculus, Remote)
    previous_token_env = System.get_env("OMUNCULUS_REMOTE_TEST_TOKEN")
    previous_unrelated_env = System.get_env("OMUNCULUS_UNRELATED_HOST_SECRET")

    System.put_env("OMUNCULUS_REMOTE_TEST_TOKEN", token)
    System.put_env("OMUNCULUS_UNRELATED_HOST_SECRET", "do-not-leak-me")

    on_exit(fn ->
      if Process.alive?(recorder), do: Agent.stop(recorder)
      if Process.alive?(notify), do: Agent.stop(notify)

      restore_app_env(Remote, previous_app_env)
      restore_env("OMUNCULUS_REMOTE_TEST_TOKEN", previous_token_env)
      restore_env("OMUNCULUS_UNRELATED_HOST_SECRET", previous_unrelated_env)
    end)

    %{
      base_url: "http://127.0.0.1:#{port}",
      token: token,
      recorder: recorder,
      notify: notify
    }
  end

  describe "Execution.backend/1" do
    test "dispatches remote to Execution.Remote and keeps bubblewrap as default" do
      assert {:ok, Remote} = Execution.backend("remote")
      assert {:ok, Bubblewrap} = Execution.backend("bubblewrap")
      assert {:ok, Bubblewrap} = Execution.backend(nil)
      assert {:error, {:backend, "unknown"}} = Execution.backend("unknown")
    end
  end

  describe "HTTP+Bearer transport" do
    test "starts remote command with Bearer token from token_env, streams output, and does not leak host secrets",
         %{base_url: base_url, recorder: recorder} do
      ref = make_ref()

      {:ok, command} =
        Command.new("/usr/bin/echo", ["hello", "world"],
          cwd: System.tmp_dir!(),
          secrets: %{"HOST_API_KEY" => "super-secret-value"}
        )

      policy =
        remote_policy(
          node: "east",
          nodes: %{
            "east" => %{
              url: base_url,
              node: nil,
              token_env: "OMUNCULUS_REMOTE_TEST_TOKEN",
              auth: nil
            }
          }
        )

      assert {:ok, handle} = Remote.start(command, policy, self(), ref)
      assert :ok = Remote.write(handle, " + stdin")
      assert :ok = Remote.close_input(handle)

      assert_receive {:execution, ^ref, {:stdout, "hello world + stdin"}}, 2_000
      assert_receive {:execution, ^ref, {:stderr, "info\n"}}, 2_000
      assert_receive {:execution, ^ref, {:exit, 0}}, 2_000
      assert 0 = Remote.exit_status(handle, 99)
      assert :ok = Remote.cleanup(handle)

      [recorded] = Agent.get(recorder, & &1)

      assert recorded.body == %{
               "command" => "/usr/bin/echo",
               "args" => ["hello", "world"],
               "stdin" => " + stdin",
               "cwd" => System.tmp_dir!(),
               "timeout_ms" => policy.limits.timeout_ms
             }

      serialized = Jason.encode!(recorded.body)
      refute serialized =~ "super-secret-value"
      refute serialized =~ "do-not-leak-me"
    end

    test "streams NDJSON stdout and stderr chunks in order through Execution.run/3", %{
      base_url: base_url,
      token: token
    } do
      {:ok, command} = Command.new("/usr/bin/stream")

      policy =
        remote_policy(node: %{name: "stream_node", url: base_url, token: token})

      assert {:ok, result} = Execution.run(command, policy)
      assert result.stdout == "chunk-1\nchunk-2\n"
      assert result.stderr == "warn-1\nwarn-2\n"
      assert result.status == 0
    end

    test "delivers individual streamed chunks in order to owner via Remote.start/4", %{
      base_url: base_url,
      token: token
    } do
      ref = make_ref()
      {:ok, command} = Command.new("/usr/bin/stream")
      policy = remote_policy(node: %{name: "stream_node", url: base_url, token: token})

      assert {:ok, handle} = Remote.start(command, policy, self(), ref)
      assert :ok = Remote.close_input(handle)

      assert_receive {:execution, ^ref, {:stdout, "chunk-1\n"}}, 2_000
      assert_receive {:execution, ^ref, {:stderr, "warn-1\n"}}, 2_000
      assert_receive {:execution, ^ref, {:stdout, "chunk-2\n"}}, 2_000
      assert_receive {:execution, ^ref, {:stderr, "warn-2\n"}}, 2_000
      assert_receive {:execution, ^ref, {:exit, 0}}, 2_000
    end

    test "propagates non-zero exit status from remote node", %{base_url: base_url, token: token} do
      {:ok, command} = Command.new("/usr/bin/fail")
      policy = remote_policy(node: %{name: "worker", url: base_url, token: token})

      assert {:error, {:exit, 42, "partial\n", "boom\n"}} = Execution.run(command, policy)
    end

    test "rejects 401 unauthorized with {:remote_node, name, :unauthorized}", %{
      base_url: base_url
    } do
      {:ok, command} = Command.new("/usr/bin/echo", ["hi"])

      policy =
        remote_policy(
          node: "east",
          nodes: %{
            "east" => %{url: base_url, node: nil, token: "wrong-token", token_env: nil, auth: nil}
          }
        )

      assert {:error, {:remote_node, "east", :unauthorized} = reason} =
               Execution.run(command, policy)

      assert Errors.format(reason) == "remote node east rejected credentials"
    end

    test "returns {:remote_node, name, {:http, status, body}} on non-2xx HTTP responses", %{
      base_url: base_url,
      token: token
    } do
      {:ok, command} = Command.new("/usr/bin/error503")
      policy = remote_policy(node: %{name: "east", url: base_url, token: token})

      assert {:error, {:remote_node, "east", {:http, 503, "worker overloaded"}} = reason} =
               Execution.run(command, policy)

      assert Errors.format(reason) == "remote node east returned HTTP 503"
    end

    test "returns {:remote_node, name, :timeout} when HTTP request exceeds timeout_ms", %{
      base_url: base_url,
      token: token
    } do
      ref = make_ref()
      {:ok, command} = Command.new("/usr/bin/slow", ["500"])

      policy =
        remote_policy(
          node: %{name: "slow_worker", url: base_url, token: token},
          limits: %{timeout_ms: 80}
        )

      assert {:ok, handle} = Remote.start(command, policy, self(), ref)
      assert :ok = Remote.close_input(handle)

      assert_receive {:execution, ^ref, {:error, {:remote_node, "slow_worker", :timeout}}}, 2_000
      assert :ok = Remote.cleanup(handle)
    end

    test "resolves named node from Application env", %{base_url: base_url} do
      Application.put_env(:omunculus, Remote,
        node: "app_worker",
        nodes: %{
          "app_worker" => %{
            url: base_url,
            node: nil,
            token_env: "OMUNCULUS_REMOTE_TEST_TOKEN",
            auth: nil
          }
        }
      )

      {:ok, command} = Command.new("/usr/bin/echo", ["from-app-env"])
      policy = remote_policy()

      assert {:ok, %{stdout: "from-app-env", status: 0}} = Execution.run(command, policy)
    end
  end

  describe "unreachable and unknown nodes" do
    test "returns {:remote_node, name, :unreachable} for unreachable HTTP endpoint" do
      {:ok, command} = Command.new("/usr/bin/echo", ["hi"])

      policy =
        remote_policy(
          node: %{name: "down_http", url: "http://127.0.0.1:1", token: "tok"},
          limits: %{timeout_ms: 500}
        )

      assert {:error, {:remote_node, "down_http", :unreachable} = reason} =
               Execution.run(command, policy)

      assert Errors.format(reason) == "remote node down_http is unreachable"
    end

    test "returns {:remote_node, name, :unreachable} for unreachable BEAM node" do
      {:ok, command} = Command.new("/usr/bin/echo", ["hi"])

      policy =
        remote_policy(
          node: "beam_ghost",
          nodes: %{
            "beam_ghost" => %{
              url: nil,
              node: "omunculus_nonexistent_worker@127.0.0.1",
              token_env: nil,
              auth: nil
            }
          }
        )

      assert {:error, {:remote_node, "beam_ghost", :unreachable}} = Execution.run(command, policy)
    end

    test "returns {:remote_node, name, :unknown} when named node is not configured" do
      ref = make_ref()
      {:ok, command} = Command.new("/usr/bin/echo", ["hi"])
      policy = remote_policy(node: "ghost", nodes: %{})

      assert {:error, {:remote_node, "ghost", :unknown}} =
               Remote.start(command, policy, self(), ref)
    end
  end

  describe "stop, interrupt, cleanup, and input lifecycle" do
    test "stops an in-flight HTTP execution cleanly without crashing caller and cleans up idempotently",
         %{base_url: base_url, token: token, notify: notify} do
      test_pid = self()
      Agent.update(notify, fn _ -> test_pid end)
      ref = make_ref()
      {:ok, command} = Command.new("/usr/bin/slow", ["2000"])
      policy = remote_policy(node: %{name: "slow_worker", url: base_url, token: token})

      assert {:ok, handle} = Remote.start(command, policy, self(), ref)
      assert :ok = Remote.close_input(handle)
      assert_receive :slow_request_started, 2_000

      assert {:error, :input_closed} = Remote.write(handle, "late")
      assert {:error, :input_closed} = Remote.close_input(handle)
      assert :ok = Remote.interrupt(handle)
      assert :ok = Remote.stop(handle, :cancelled)
      assert_receive {:execution, ^ref, {:exit, 1}}, 1_000
      assert :ok = Remote.stop(handle, :cancelled)
      refute_receive {:execution, ^ref, {:exit, _}}, 50
      assert :ok = Remote.cleanup(handle)
      assert :ok = Remote.cleanup(handle)
    end

    test "stops via Execution.stop/2 and releases the limiter lease", %{
      base_url: base_url,
      token: token,
      notify: notify
    } do
      test_pid = self()
      Agent.update(notify, fn _ -> test_pid end)
      ref = make_ref()
      {:ok, slow_cmd} = Command.new("/usr/bin/slow", ["2000"])

      policy =
        remote_policy(
          node: %{name: "slow_worker", url: base_url, token: token},
          limits: %{max_concurrent: 1, max_queue: 1, queue_timeout_ms: 200}
        )

      assert {:ok, handle} = Execution.start(slow_cmd, policy, self(), ref)
      assert_receive :slow_request_started, 2_000

      assert :ok = Execution.stop(handle, :cancelled)
      assert_receive {:execution, ^ref, {:error, :cancelled}}, 2_000

      # Lease is released immediately after stop finishes.
      {:ok, echo_cmd} = Command.new("/usr/bin/echo", ["after-stop"])
      assert {:ok, %{stdout: "after-stop", status: 0}} = Execution.run(echo_cmd, policy)
    end
  end

  defp remote_policy(opts \\ []) do
    base =
      ExecutionPolicyFixtures.policy([System.tmp_dir!()], limits: Keyword.get(opts, :limits, %{}))

    policy = %Policy{base | backend: "remote", sandbox: nil}

    policy =
      case Keyword.fetch(opts, :node) do
        {:ok, node} -> Map.put(policy, :node, node)
        :error -> policy
      end

    case Keyword.fetch(opts, :nodes) do
      {:ok, nodes} -> Map.put(policy, :nodes, nodes)
      :error -> policy
    end
  end

  defp restore_app_env(key, nil), do: Application.delete_env(:omunculus, key)
  defp restore_app_env(key, value), do: Application.put_env(:omunculus, key, value)

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)
end
