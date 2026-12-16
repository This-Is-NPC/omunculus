defmodule Omunculus.Mcp do
  @moduledoc """
  Exchanges JSON-RPC messages with one MCP server through either a short-lived
  sandboxed stdio session or a Streamable HTTP endpoint. Every discovery and
  call hands only that server's resolved secrets to its own transport.
  """

  alias Omunculus.Execution
  alias Omunculus.Execution.{Command, Policy, Program, Session}

  @type server :: Omunculus.Config.mcp_server()
  @type secrets :: %{String.t() => String.t()}

  @spec list_tools(server, Policy.t(), secrets) ::
          {:ok, [%{name: String.t(), description: String.t(), parameters: map}]} | {:error, term}
  def list_tools(%{url: url} = server, %Policy{} = policy, secrets) when is_binary(url) do
    with_http_session(server, policy, secrets, fn http_state ->
      with {:ok, result, _state} <- http_request(http_state, "tools/list", %{}) do
        {:ok, result |> Map.get("tools", []) |> Enum.map(&to_tool/1)}
      end
    end)
  end

  def list_tools(server, %Policy{} = policy, secrets) do
    with_session(server, policy, secrets, fn state ->
      with {:ok, result, _state} <- request(state, "tools/list", %{}) do
        {:ok, result |> Map.get("tools", []) |> Enum.map(&to_tool/1)}
      end
    end)
  end

  @spec call(server, String.t(), map, Policy.t(), secrets) ::
          {:ok, %{ok: boolean, output: String.t(), emit: []}} | {:error, term}
  def call(%{url: url} = server, name, args, %Policy{} = policy, secrets) when is_binary(url) do
    with_http_session(server, policy, secrets, fn http_state ->
      with {:ok, result, _state} <-
             http_request(http_state, "tools/call", %{name: name, arguments: args}) do
        {:ok, to_call_result(result)}
      end
    end)
  end

  def call(server, name, args, %Policy{} = policy, secrets) do
    with_session(server, policy, secrets, fn state ->
      with {:ok, result, _state} <- request(state, "tools/call", %{name: name, arguments: args}) do
        {:ok, to_call_result(result)}
      end
    end)
  end

  @spec implementation_roots([server]) :: [String.t()]
  def implementation_roots(servers) do
    servers
    |> Enum.flat_map(fn
      %{command: [program | _]} -> implementation_root(program)
      _ -> []
    end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp with_session(server, policy, secrets, fun) do
    with {:ok, command} <- command(server, policy, secrets) do
      case Execution.start(command, policy) do
        {:ok, handle} ->
          try do
            state = %{handle: handle, server: server, buffer: "", stderr: "", policy: policy}

            with {:ok, state} <- initialize(state), do: fun.(state)
          after
            Session.stop(handle)
          end

        {:error, reason} ->
          {:error, {:mcp, server.name, {:execution, reason}}}
      end
    else
      {:error, {:mcp, reason}} -> {:error, {:mcp, server.name, reason}}
      {:error, _reason} = error -> error
    end
  end

  defp command(%{command: [program | args]}, policy, secrets) do
    with {:ok, executable} <- executable(program, policy),
         {:ok, command} <-
           Command.new(
             "/usr/bin/sh",
             ["-c", policy.sandbox.exec, "omunculus-mcp", executable | args],
             cwd: Path.dirname(executable),
             secrets: secrets
           ) do
      {:ok, command}
    end
  end

  defp command(_server, _policy, _secrets), do: {:error, :invalid_command}

  defp initialize(state) do
    with {:ok, _result, state} <-
           request(state, "initialize", %{
             protocolVersion: state.server.protocol_version,
             capabilities: %{},
             clientInfo: %{name: "omunculus", version: "0.1.0"}
           }),
         :ok <- notify(state, "notifications/initialized", %{}) do
      {:ok, state}
    end
  end

  defp notify(state, method, params) do
    send_message(state.handle, %{jsonrpc: "2.0", method: method, params: params})
  end

  defp request(state, method, params) do
    id = System.unique_integer([:positive, :monotonic])

    with :ok <-
           send_message(state.handle, %{jsonrpc: "2.0", id: id, method: method, params: params}) do
      await(state, id, Policy.deadline(state.policy))
    end
  end

  defp send_message(handle, message), do: Execution.write(handle, Jason.encode!(message) <> "\n")

  defp await(state, id, deadline) do
    case next_message(state) do
      {:ok, message, state} -> handle_message(state, id, message, deadline)
      :more -> receive_message(state, id, deadline)
      {:error, _reason} = error -> error
    end
  end

  defp handle_message(state, id, %{"id" => id, "result" => result}, _deadline),
    do: {:ok, result, state}

  defp handle_message(state, id, %{"id" => id, "error" => error}, _deadline),
    do: {:error, {:mcp, state.server.name, error}}

  defp handle_message(state, id, _message, deadline), do: await(state, id, deadline)

  defp receive_message(state, id, deadline) do
    receive do
      {:execution, ref, {:stdout, bytes}} when ref == state.handle.ref ->
        await(%{state | buffer: state.buffer <> bytes}, id, deadline)

      {:execution, ref, {:stderr, bytes}} when ref == state.handle.ref ->
        await(%{state | stderr: state.stderr <> bytes}, id, deadline)

      {:execution, ref, {:exit, status}} when ref == state.handle.ref ->
        {:error, {:mcp, state.server.name, {:exit, status}}}

      {:execution, ref, {:error, reason}} when ref == state.handle.ref ->
        {:error, {:mcp, state.server.name, {:execution, reason}}}
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        {:error, {:mcp, state.server.name, :timeout}}
    end
  end

  defp next_message(%{buffer: buffer} = state) do
    case String.split(buffer, "\n", parts: 2) do
      [line, rest] ->
        case Jason.decode(line) do
          {:ok, message} when is_map(message) -> {:ok, message, %{state | buffer: rest}}
          _ -> {:error, {:mcp, state.server.name, :invalid_output}}
        end

      [_partial] ->
        :more
    end
  end

  defp executable(program, policy) do
    if Program.path?(program) do
      with {:ok, executable} <- canonical_file(program),
           true <- Policy.readable?(policy, executable) do
        {:ok, executable}
      else
        false -> {:error, :command_outside_policy}
        {:error, _reason} = error -> error
      end
    else
      with :error <- Program.runtime(program, policy), do: {:error, {:mcp, :not_found}}
    end
  end

  defp implementation_root(program) do
    if Program.path?(program) do
      case canonical_file(program) do
        {:ok, executable} -> [Path.dirname(executable)]
        {:error, _reason} -> []
      end
    else
      []
    end
  end

  defp canonical_file(path) do
    case Program.file(path) do
      {:ok, _executable} = found -> found
      {:error, :not_a_file} -> {:error, {:mcp, :not_found}}
      {:error, reason} -> {:error, {:mcp, reason}}
    end
  end

  defp to_tool(tool) do
    %{
      name: tool["name"],
      description: tool["description"] || "",
      parameters: tool["inputSchema"] || %{}
    }
  end

  defp to_call_result(result) do
    output =
      result
      |> Map.get("content", [])
      |> Enum.filter(&(&1["type"] == "text"))
      |> Enum.map(& &1["text"])
      |> Enum.join("\n")

    %{ok: !result["isError"], output: output, emit: []}
  end

  defp with_http_session(server, %Policy{network: "none"}, _secrets, _fun) do
    {:error, {:mcp, server.name, :network_denied}}
  end

  defp with_http_session(server, policy, secrets, fun) do
    with {:ok, headers} <- render_http_headers(server, secrets) do
      state = %{
        server: server,
        policy: policy,
        deadline: http_deadline(policy, server),
        headers: headers,
        session_id: nil
      }

      with {:ok, state} <- http_initialize_session(state) do
        try do
          with {:ok, state} <- http_notify(state, "notifications/initialized", %{}),
               do: fun.(state)
        after
          close_http_session(state)
        end
      end
    end
  end

  defp render_http_headers(server, secrets) do
    custom = Map.get(server, :headers) || %{}

    with {:ok, rendered} <- interpolate_headers(custom, secrets, server.name) do
      defaults = %{
        "accept" => "application/json, text/event-stream",
        "content-type" => "application/json",
        "mcp-protocol-version" => server.protocol_version
      }

      {:ok, Map.merge(defaults, rendered)}
    end
  end

  defp interpolate_headers(headers, secrets, server_name) do
    Enum.reduce_while(headers, {:ok, %{}}, fn {key, value}, {:ok, acc} ->
      case interpolate_header_value(value, secrets, server_name) do
        {:ok, rendered} -> {:cont, {:ok, Map.put(acc, String.downcase(key), rendered)}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp interpolate_header_value(value, secrets, server_name) do
    keys =
      Regex.scan(~r/\$\{([A-Za-z_][A-Za-z0-9_]*)\}/, value, capture: :all_but_first)
      |> List.flatten()

    case Enum.find(keys, &(not Map.has_key?(secrets, &1))) do
      nil ->
        rendered =
          Regex.replace(~r/\$\{([A-Za-z_][A-Za-z0-9_]*)\}/, value, fn _, var ->
            Map.fetch!(secrets, var)
          end)

        if String.contains?(rendered, ["\r", "\n", <<0>>]) do
          {:error, {:mcp, server_name, {:invalid, :headers}}}
        else
          {:ok, rendered}
        end

      missing ->
        {:error, {:mcp, server_name, {:missing_secret, missing}}}
    end
  end

  defp http_initialize_session(state) do
    with {:ok, _result, state} <-
           http_request(state, "initialize", %{
             protocolVersion: state.server.protocol_version,
             capabilities: %{},
             clientInfo: %{name: "omunculus", version: "0.1.0"}
           }) do
      {:ok, state}
    end
  end

  defp close_http_session(%{session_id: nil}), do: :ok

  defp close_http_session(state) do
    headers =
      state.headers
      |> Map.drop(["content-type"])
      |> maybe_add_session_header(state.session_id)
      |> Map.to_list()

    Req.delete(state.server.url,
      headers: headers,
      receive_timeout: max(min(remaining_ms(state), 2_000), 250),
      redirect: false,
      retry: false
    )

    :ok
  rescue
    _ -> :ok
  catch
    _, _ -> :ok
  end

  defp http_notify(state, method, params) do
    payload = %{jsonrpc: "2.0", method: method, params: params}

    case http_post(state, payload) do
      {:ok, %Req.Response{status: status} = resp} when status in [200, 202, 204, 405] ->
        {:ok, maybe_put_session_id(state, resp)}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:mcp, state.server.name, {:http_status, status}}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp http_request(state, method, params) do
    id = System.unique_integer([:positive, :monotonic])
    payload = %{jsonrpc: "2.0", id: id, method: method, params: params}

    case http_post(state, payload) do
      {:ok, %Req.Response{status: status} = resp} when status in 200..299 ->
        state = maybe_put_session_id(state, resp)

        case decode_http_rpc(resp, id, state.server.name) do
          {:ok, result} -> {:ok, result, state}
          {:error, _reason} = error -> error
        end

      {:ok, %Req.Response{status: status}} ->
        {:error, {:mcp, state.server.name, {:http_status, status}}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp http_post(state, payload) do
    remaining = remaining_ms(state)

    if remaining <= 0 do
      {:error, {:mcp, state.server.name, :timeout}}
    else
      headers =
        state.headers
        |> maybe_add_session_header(state.session_id)
        |> Map.to_list()

      case Req.post(state.server.url,
             json: payload,
             headers: headers,
             receive_timeout: remaining,
             redirect: false,
             retry: false
           ) do
        {:ok, resp} ->
          {:ok, resp}

        {:error, %Req.TransportError{reason: :timeout}} ->
          {:error, {:mcp, state.server.name, :timeout}}

        {:error, %{reason: :timeout}} ->
          {:error, {:mcp, state.server.name, :timeout}}

        {:error, reason} ->
          {:error, {:mcp, state.server.name, {:http_error, reason}}}
      end
    end
  end

  defp http_deadline(policy, server) do
    policy_deadline = Policy.deadline(policy)

    case Map.get(server, :timeout_ms) do
      ms when is_integer(ms) and ms > 0 ->
        min(policy_deadline, System.monotonic_time(:millisecond) + ms)

      _ ->
        policy_deadline
    end
  end

  defp remaining_ms(%{deadline: deadline}),
    do: deadline - System.monotonic_time(:millisecond)

  defp maybe_add_session_header(headers, nil), do: headers
  defp maybe_add_session_header(headers, id), do: Map.put(headers, "mcp-session-id", id)

  defp maybe_put_session_id(state, resp) do
    case Req.Response.get_header(resp, "mcp-session-id") do
      [id | _] when is_binary(id) and id != "" -> %{state | session_id: id}
      _ -> state
    end
  end

  defp decode_http_rpc(resp, id, server_name) do
    content_type =
      resp
      |> Req.Response.get_header("content-type")
      |> Enum.join(";")
      |> String.downcase()

    cond do
      String.contains?(content_type, "text/event-stream") ->
        decode_sse_rpc(resp.body, id, server_name)

      is_map(resp.body) ->
        extract_rpc_result(resp.body, id, server_name)

      is_binary(resp.body) ->
        case Jason.decode(resp.body) do
          {:ok, message} when is_map(message) -> extract_rpc_result(message, id, server_name)
          _ -> {:error, {:mcp, server_name, :invalid_output}}
        end

      true ->
        {:error, {:mcp, server_name, :invalid_output}}
    end
  end

  defp decode_sse_rpc(body, id, server_name) when is_binary(body) do
    messages =
      body
      |> String.replace("\r\n", "\n")
      |> String.replace("\r", "\n")
      |> String.split("\n\n", trim: true)
      |> Enum.flat_map(&decode_sse_block/1)

    case Enum.find(messages, &(&1["id"] == id)) do
      nil -> {:error, {:mcp, server_name, :invalid_output}}
      message -> extract_rpc_result(message, id, server_name)
    end
  end

  defp decode_sse_rpc(_body, _id, server_name),
    do: {:error, {:mcp, server_name, :invalid_output}}

  defp decode_sse_block(block) do
    data =
      block
      |> String.split("\n")
      |> Enum.reduce([], fn
        "data: " <> rest, acc -> [rest | acc]
        "data:" <> rest, acc -> [rest | acc]
        _line, acc -> acc
      end)
      |> Enum.reverse()
      |> Enum.join("\n")
      |> String.trim()

    if data == "" or data == "[DONE]" do
      []
    else
      case Jason.decode(data) do
        {:ok, message} when is_map(message) -> [message]
        _ -> []
      end
    end
  end

  defp extract_rpc_result(%{"id" => id, "result" => result}, id, _server_name), do: {:ok, result}

  defp extract_rpc_result(%{"id" => id, "error" => error}, id, server_name),
    do: {:error, {:mcp, server_name, error}}

  defp extract_rpc_result(_message, _id, server_name),
    do: {:error, {:mcp, server_name, :invalid_output}}
end
