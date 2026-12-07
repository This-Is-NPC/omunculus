defmodule Omunculus.Tools.WebSearchTest do
  use ExUnit.Case, async: false

  import Plug.Conn

  alias Omunculus.ExecutionPolicyFixtures
  alias Omunculus.Tool.{Catalog, Invoke}
  alias Omunculus.Tools.{Out, WebSearch}

  defmodule Stub do
    @behaviour Plug

    def init(opts), do: opts

    def call(conn, _opts) do
      conn = fetch_query_params(conn)

      case conn.request_path do
        "/json" ->
          query = conn.query_params["q"] || ""

          results =
            for i <- 1..7 do
              %{
                "title" => "Result #{i} for #{query}",
                "url" => "https://example.com/#{i}",
                "snippet" => "Snippet number #{i}"
              }
            end

          conn
          |> put_resp_content_type("application/json")
          |> send_resp(200, Jason.encode!(%{"results" => results}))

        "/ddg" ->
          payload = %{
            "Heading" => "Elixir",
            "AbstractText" => "Elixir is a dynamic, functional language.",
            "AbstractURL" => "https://elixir-lang.org/",
            "RelatedTopics" => [
              %{
                "Text" => "HexDocs - Elixir documentation hub",
                "FirstURL" => "https://hexdocs.pm/"
              },
              %{
                "Name" => "Ecosystem",
                "Topics" => [
                  %{
                    "Text" => "Phoenix - Web framework for Elixir",
                    "FirstURL" => "https://phoenixframework.org/"
                  }
                ]
              }
            ]
          }

          conn
          |> put_resp_content_type("application/json")
          |> send_resp(200, Jason.encode!(payload))

        "/html" ->
          html = """
          <html><body>
            <div class="result">
              <a class="result__a" href="/l/?uddg=https%3A%2F%2Fexample.org%2Fguide">Elixir &amp; OTP Guide</a>
              <a class="result__snippet">Learn <b>concurrent</b> programming cleanly.</a>
            </div>
            <div class="result">
              <a class="result__a" href="https://example.net/ref">Reference &lt;v1&gt;</a>
              <div class="result__snippet">API reference &amp; examples.</div>
            </div>
          </body></html>
          """

          conn
          |> put_resp_content_type("text/html")
          |> send_resp(200, html)

        "/empty" ->
          conn
          |> put_resp_content_type("application/json")
          |> send_resp(200, Jason.encode!(%{"results" => []}))

        "/bad-json" ->
          conn
          |> put_resp_content_type("application/json")
          |> send_resp(200, "{not valid json")

        "/status/500" ->
          send_resp(conn, 500, "internal server error")

        "/status/429" ->
          send_resp(conn, 429, "rate limited")

        "/slow" ->
          Process.sleep(400)

          conn
          |> put_resp_content_type("application/json")
          |> send_resp(200, Jason.encode!(%{"results" => []}))

        _ ->
          send_resp(conn, 404, "not found")
      end
    end
  end

  setup do
    {:ok, server} =
      Bandit.start_link(plug: Stub, port: 0, ip: :loopback, startup_log: false)

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    on_exit(fn -> if Process.alive?(server), do: Supervisor.stop(server) end)

    %{base_url: "http://127.0.0.1:#{port}"}
  end

  @input %{
    name: "web_search",
    args: %{},
    view: %{},
    run_id: nil,
    work_id: nil,
    workspace: nil,
    roots: []
  }

  test "returns formatted JSON search results respecting default and explicit limits", %{
    base_url: base_url
  } do
    default_input = %{@input | args: %{"query" => "elixir", "endpoint" => base_url <> "/json"}}
    assert %{"ok" => true, "output" => output, "emit" => []} = WebSearch.run(default_input)
    assert output =~ "1. Result 1 for elixir"
    assert output =~ "5. Result 5 for elixir"
    refute output =~ "6. Result 6 for elixir"

    limited_input = %{
      @input
      | args: %{"query" => "elixir", "limit" => 2, "endpoint" => base_url <> "/json"}
    }

    assert %{"ok" => true, "output" => limited} = WebSearch.run(limited_input)
    assert limited =~ "1. Result 1 for elixir"
    assert limited =~ "2. Result 2 for elixir"
    refute limited =~ "3. Result 3 for elixir"

    cli_limit_input = %{
      @input
      | args: %{"query" => "elixir", "limit" => "3", "endpoint" => base_url <> "/json"}
    }

    assert %{"ok" => true, "output" => cli_limited} = WebSearch.run(cli_limit_input)
    assert cli_limited =~ "3. Result 3 for elixir"
    refute cli_limited =~ "4. Result 4 for elixir"
  end

  test "parses DuckDuckGo Instant Answer JSON including nested topics", %{base_url: base_url} do
    input = %{@input | args: %{"query" => "elixir", "endpoint" => base_url <> "/ddg"}}

    assert %{"ok" => true, "output" => output, "emit" => []} = WebSearch.run(input)
    assert output =~ "1. Elixir"
    assert output =~ "https://elixir-lang.org/"
    assert output =~ "Elixir is a dynamic, functional language."
    assert output =~ "2. HexDocs"
    assert output =~ "https://hexdocs.pm/"
    assert output =~ "3. Phoenix"
    assert output =~ "https://phoenixframework.org/"
  end

  test "parses HTML search results and decodes redirect URLs and entities", %{base_url: base_url} do
    input = %{@input | args: %{"query" => "elixir", "endpoint" => base_url <> "/html"}}

    assert %{"ok" => true, "output" => output, "emit" => []} = WebSearch.run(input)
    assert output =~ "1. Elixir & OTP Guide"
    assert output =~ "https://example.org/guide"
    assert output =~ "Learn concurrent programming cleanly."
    assert output =~ "2. Reference <v1>"
    assert output =~ "https://example.net/ref"
  end

  test "resolves endpoint from settings view and OMUNCULUS_SEARCH_URL env var", %{
    base_url: base_url
  } do
    view_input = %{
      @input
      | args: %{"query" => "settings"},
        view: %{"web_search" => %{"endpoint" => base_url <> "/json"}}
    }

    assert %{"ok" => true, "output" => view_output} = WebSearch.run(view_input)
    assert view_output =~ "Result 1 for settings"

    previous = System.get_env("OMUNCULUS_SEARCH_URL")

    on_exit(fn ->
      if is_nil(previous),
        do: System.delete_env("OMUNCULUS_SEARCH_URL"),
        else: System.put_env("OMUNCULUS_SEARCH_URL", previous)
    end)

    System.put_env("OMUNCULUS_SEARCH_URL", base_url <> "/json")

    env_input = %{@input | args: %{"query" => "env-search"}}
    assert %{"ok" => true, "output" => env_output} = WebSearch.run(env_input)
    assert env_output =~ "Result 1 for env-search"
  end

  test "enforces execution policy network ceiling", %{base_url: base_url} do
    input = %{@input | args: %{"query" => "elixir", "endpoint" => base_url <> "/json"}}

    denied_policy = ExecutionPolicyFixtures.policy([System.tmp_dir!()], network: "none")

    assert %{"ok" => false, "output" => message, "emit" => []} =
             WebSearch.run(input, denied_policy)

    assert message == Out.closed_network()

    allowed_policy = ExecutionPolicyFixtures.policy([System.tmp_dir!()], network: "host")

    assert %{"ok" => true, "output" => output, "emit" => []} =
             WebSearch.run(input, allowed_policy)

    assert output =~ "Result 1 for elixir"
  end

  test "rejects empty queries, invalid limits, and invalid endpoints", %{base_url: base_url} do
    assert %{"ok" => false, "output" => "query required"} = WebSearch.run(%{@input | args: %{}})

    assert %{"ok" => false, "output" => "query required"} =
             WebSearch.run(%{@input | args: %{"query" => "   "}})

    for bad_limit <- [0, 11, -2, "0", "11", "nope"] do
      input = %{
        @input
        | args: %{"query" => "elixir", "limit" => bad_limit, "endpoint" => base_url <> "/json"}
      }

      assert %{"ok" => false, "output" => msg} = WebSearch.run(input)
      assert msg =~ "limit must be an integer between 1 and 10"
    end

    for bad_endpoint <- ["", "not-a-url", "file:///etc/passwd", "ftp://example.com"] do
      input = %{@input | args: %{"query" => "elixir", "endpoint" => bad_endpoint}}
      assert %{"ok" => false, "output" => msg} = WebSearch.run(input)
      assert msg =~ "endpoint must be an http or https URL"
    end
  end

  test "handles empty results, non-200 HTTP errors, invalid JSON, timeouts, and unreachable hosts",
       %{base_url: base_url} do
    empty_input = %{@input | args: %{"query" => "nothing", "endpoint" => base_url <> "/empty"}}

    assert %{"ok" => true, "output" => "No results found for: nothing"} =
             WebSearch.run(empty_input)

    err_500 = %{@input | args: %{"query" => "elixir", "endpoint" => base_url <> "/status/500"}}

    assert %{"ok" => false, "output" => "search request failed with HTTP 500"} =
             WebSearch.run(err_500)

    err_429 = %{@input | args: %{"query" => "elixir", "endpoint" => base_url <> "/status/429"}}

    assert %{"ok" => false, "output" => "search request failed with HTTP 429"} =
             WebSearch.run(err_429)

    bad_json = %{@input | args: %{"query" => "elixir", "endpoint" => base_url <> "/bad-json"}}

    assert %{"ok" => false, "output" => "search endpoint returned invalid JSON"} =
             WebSearch.run(bad_json)

    slow_input = %{
      @input
      | args: %{"query" => "elixir", "endpoint" => base_url <> "/slow"},
        view: %{"web_search" => %{"timeout_ms" => 50}}
    }

    assert %{"ok" => false, "output" => "search request timed out"} = WebSearch.run(slow_input)

    unreachable = %{@input | args: %{"query" => "elixir", "endpoint" => "http://127.0.0.1:1"}}
    assert %{"ok" => false, "output" => msg} = WebSearch.run(unreachable)
    assert msg =~ "search request failed:"
  end

  test "builtin catalog discovers web_search and Invoke.call wires it cleanly", %{
    base_url: base_url
  } do
    catalog = Catalog.unconfigured()

    assert %{"web_search" => manifest} = catalog
    assert manifest.triggers == ["model", "cli"]
    assert manifest.module == "Omunculus.Tools.WebSearch"
    assert manifest.parameters["required"] == ["query"]
    assert Map.has_key?(manifest.parameters["properties"], "limit")
    assert Map.has_key?(manifest.parameters["properties"], "endpoint")

    policy = ExecutionPolicyFixtures.policy([System.tmp_dir!()], network: "host")

    input = %{
      @input
      | args: %{"query" => "beam", "limit" => 2, "endpoint" => base_url <> "/json"}
    }

    assert {:ok, result} = Invoke.call(manifest, input, policy)
    assert result.ok == true
    assert result.emit == []
    assert result.chain == []
    assert result.output == WebSearch.run(input, policy)["output"]
  end
end
