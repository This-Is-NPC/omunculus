for file <-
      ~w(requests person project task judge deploy score resources report selftest suite usage deadline runner),
    do: Code.require_file("../../eval/lib/#{file}.ex", __DIR__)

defmodule Omunculus.EvalMultiClientTest do
  use ExUnit.Case, async: false

  alias EquivalentExchange.{Project, Runner, Task}
  alias Omunculus.{Config, Fixtures}

  @clients """
  scenario = "conversation"
  configurations = ["agency"]

  [expect]
  outcome = ["done"]

  [[clients]]
  id = "alpha"
  instruction = "ALPHA-111 wants a page."
  facts = "You are Alpha."
  follow_ups = ["Thanks."]

  [[clients]]
  id = "beta"
  instruction = "BETA-222 wants a page."
  facts = "You are Beta."
  """

  defp task!(toml) do
    dir = Fixtures.tmp_dir()
    File.write!(Path.join(dir, "instruction.md"), "Two clients.")
    File.write!(Path.join(dir, "task.toml"), toml)
    Task.load!(dir)
  end

  describe "a task's clients" do
    test "are read with their facts and follow-ups" do
      assert %Task{clients: [alpha, beta], person: nil} = task!(@clients)

      assert alpha == %{
               "id" => "alpha",
               "instruction" => "ALPHA-111 wants a page.",
               "facts" => "You are Alpha.",
               "follow_ups" => ["Thanks."]
             }

      assert beta["id"] == "beta"
    end

    test "are none for a task of one person" do
      assert %Task{clients: []} =
               task!("scenario = \"c\"\nconfigurations = [\"x\"]\n[expect]\noutcome = [\"done\"]")
    end

    test "are refused without a field, with an unknown one or with the same id twice" do
      for {toml, message} <- [
            {String.replace(@clients, ~s(id = "beta"\n), ""), ~r/each \[\[clients\]\] has/},
            {String.replace(@clients, ~s(facts = "You are Beta."), ~s(facts = "x"\nmood = "y")),
             ~r/each \[\[clients\]\] has/},
            {String.replace(@clients, ~s(id = "beta"), ~s(id = "alpha")), ~r/ids are not unique/},
            {@clients <> "\n[person]\nfacts = \"x\"\n", ~r/exclusive/}
          ] do
        assert_raise RuntimeError, message, fn -> task!(toml) end
      end
    end
  end

  describe "the project of several clients" do
    test "keeps the conversations folder a configuration or overlay sets" do
      dir = Fixtures.tmp_dir()
      overlay = Path.join(dir, "overlay.toml")
      File.write!(overlay, "[project]\nconversations = \"clients\"\n")

      assert {:ok, path} =
               Project.build(
                 Path.join(dir, "built"),
                 "agency",
                 {"fake", false},
                 nil,
                 %{},
                 overlay
               )

      assert {:ok, config} = Config.load(path)
      assert config.conversations == "clients"
      assert Path.basename(config.root) == "workspace"
    end

    test "gets roles and a folder when it has none, and keeps the ones it has" do
      dir = Fixtures.tmp_dir()

      Fixtures.write_config(
        dir,
        "[agents.concierge]\ndepth = 0\ntext = \"c\"\ntools = [\"end\"]\n"
      )

      path = Fixtures.config_path(dir)

      assert :ok = Project.ensure_multi_client(path)

      assert {:ok, %{conversations: "clients", access: %{creator_role: "participant"}}} =
               Config.load(path)

      assert :ok = Project.ensure_multi_client(path)

      File.write!(
        path,
        File.read!(path)
        |> String.replace(~s(conversations = "clients"), ~s(conversations = "own"))
      )

      assert :ok = Project.ensure_multi_client(path)
      assert {:ok, %{conversations: "own"}} = Config.load(path)
    end
  end

  describe "queueing" do
    test "is told from what each run recorded and from when the runs overlapped" do
      start = fn queue -> %{type: "start-run", body: %{"queue" => queue}} end

      facts = %{
        events: [
          start.(%{"wait_ms" => 0, "depth" => 0, "running" => 1}),
          start.(%{"wait_ms" => 250, "depth" => 2, "running" => 1}),
          %{type: "start-run", body: %{"agent" => "concierge"}}
        ],
        runs: [
          %{
            started_at: "2026-01-01T00:00:00.000000Z",
            finished_at: "2026-01-01T00:00:01.000000Z"
          },
          %{
            started_at: "2026-01-01T00:00:01.000000Z",
            finished_at: "2026-01-01T00:00:02.000000Z"
          },
          %{
            started_at: "2026-01-01T00:00:03.000000Z",
            finished_at: "2026-01-01T00:00:05.000000Z"
          },
          %{started_at: "2026-01-01T00:00:04.000000Z", finished_at: nil}
        ]
      }

      config = %{execution: %{max_concurrent: 1, max_queue: 4, queue_timeout_ms: 500}}

      assert %{
               max_concurrent_configured: 1,
               max_queue_configured: 4,
               queue_timeout_ms_configured: 500,
               max_running: 1,
               max_concurrent_observed: 2,
               queued_runs: 1,
               max_queue_depth: 2,
               max_queue_wait_ms: 250,
               total_queue_wait_ms: 250,
               queue_errors: 2
             } =
               Runner.queueing(facts, config, [
                 {:ok, []},
                 {:error, :queue_full},
                 {:error, {:runs, [:queue_timeout]}},
                 {:error, :timeout}
               ])
    end
  end

  test "two clients at once keep to one slot and to their own conversation" do
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(dir, """
    [agents.concierge]
    depth = 0
    text = "concierge"
    tools = ["write", "end", "sandbox.write"]
    """)

    path = Fixtures.config_path(dir)

    File.write!(
      path,
      String.replace(File.read!(path), "max_concurrent = 4", "max_concurrent = 1")
    )

    Fixtures.use_model(dir, fn assembled, _tools, call ->
      token = assembled |> then(&Regex.run(~r/(ALPHA|BETA)-\d+/, &1)) |> hd()
      assert {:ok, ""} = call.("write", %{"path" => "page.txt", "content" => token})
      {:ok, "wrote #{token}"}
    end)

    replier = fn _facts, _conversation -> {:ok, :nothing} end

    result =
      Runner.converse_clients(
        task!(String.replace(@clients, ~s(follow_ups = ["Thanks."]\n), "")),
        path,
        dir,
        %{},
        nil,
        {60, 0, nil},
        replier
      )

    assert {:ok, _results} = result.status
    assert result.outcome == "answer"

    for {id, token, other} <- [
          {"alpha", "ALPHA-111", "BETA-222"},
          {"beta", "BETA-222", "ALPHA-111"}
        ] do
      client = result.clients[id]
      assert File.read!(Path.join([dir, client.folder, "page.txt"])) == token
      assert client.report =~ token
      refute client.report =~ other
      assert client.outcome == "answer"
      assert client.error == nil
    end

    refute File.exists?(Path.join(dir, "page.txt"))
    assert result.clients["alpha"].conversation_id != result.clients["beta"].conversation_id
    assert result.report =~ "[alpha]\nwrote ALPHA-111"
    assert result.report =~ "[beta]\nwrote BETA-222"

    assert [["person", "[alpha] ALPHA-111 wants a page."] | _rest] =
             Enum.map(result.played.conversation, &Tuple.to_list/1)

    assert %{
             max_concurrent_configured: 1,
             max_running: 1,
             max_concurrent_observed: 1,
             queue_errors: 0
           } = result.queueing
  end
end
