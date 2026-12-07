defmodule Omunculus.WorktreeAdvancedTest do
  use ExUnit.Case, async: false

  alias Omunculus.{ExecutionPolicyFixtures, Fixtures, Id, Worktree}
  alias Omunculus.Store.Actions.Helpers
  alias Omunculus.Store.Events
  alias Omunculus.Tool.Manifest
  alias Omunculus.Tools.Merge

  defp init_repo(dir, files \\ %{"a.txt" => "line1\norig\nline3\n"}) do
    repo = Path.join(dir, "repo")
    File.mkdir_p!(repo)
    git!(repo, ["init", "--quiet", "-b", "main"])
    git!(repo, ["config", "user.email", "test@example.com"])
    git!(repo, ["config", "user.name", "Test"])

    for {rel, content} <- files do
      full = Path.join(repo, rel)
      File.mkdir_p!(Path.dirname(full))
      File.write!(full, content)
    end

    commit!(repo, "initial")
    repo
  end

  defp setup_project(worktree_toml \\ "", files \\ %{"a.txt" => "line1\norig\nline3\n"}) do
    dir = Fixtures.tmp_dir()
    repo = init_repo(dir, files)

    Fixtures.write_config(dir, """
    [workspaces.app]
    root = "#{repo}"

    [policy]
    workspace = "app"

    [agents.concierge]
    depth = 0
    text = "c"

    [agents.worker]
    depth = 1
    text = "w"

    [workflows.delivery]
    isolate = "worktree"
    steps = [{ name = "to_do", agent = "worker" }]

    #{worktree_toml}
    """)

    project = Fixtures.open_project(dir)
    {:ok, config} = Fixtures.load_config(dir)
    %{dir: dir, repo: repo, project: project, config: config}
  end

  defp git!(cd, args) do
    {said, 0} = System.cmd("git", args, cd: cd, stderr_to_stdout: true)
    said
  end

  defp commit!(cd, message) do
    git!(cd, ["add", "--all"])
    git!(cd, ["commit", "--quiet", "-m", message])
  end

  defp insert_work(project, id, opts \\ []) do
    :ok =
      Helpers.insert_work(project.conn, %{
        id: id,
        parent_id: Keyword.get(opts, :parent_id),
        event_id: nil,
        workspace: "app",
        assignee: "worker",
        workflow: Keyword.get(opts, :workflow, "delivery"),
        stage: "to_do",
        title: Keyword.get(opts, :title, "default title"),
        goal: "g",
        at: Events.now()
      })

    {:ok, row} = Omunculus.Store.view(project.conn, "work", id)
    row
  end

  defp create_work_branch(repo, branch_name, files, message \\ "branch change") do
    git!(repo, ["checkout", "--quiet", "-b", branch_name])

    for {rel, content} <- files do
      full = Path.join(repo, rel)
      File.mkdir_p!(Path.dirname(full))
      File.write!(full, content)
    end

    commit!(repo, message)
    git!(repo, ["checkout", "--quiet", "main"])
  end

  defp find_free_port_range(count) do
    Enum.find_value(42_000..58_000, fn start_port ->
      ports = Enum.to_list(start_port..(start_port + count - 1))

      sockets =
        Enum.reduce_while(ports, [], fn port, acc ->
          case :gen_tcp.listen(port, reuseaddr: true) do
            {:ok, sock} -> {:cont, [sock | acc]}
            {:error, _} -> {:halt, {:busy, acc}}
          end
        end)

      case sockets do
        {:busy, opened} ->
          Enum.each(opened, &:gen_tcp.close/1)
          nil

        opened ->
          Enum.each(opened, &:gen_tcp.close/1)
          {start_port, start_port + count - 1}
      end
    end)
  end

  describe "configurable branch prefix" do
    test "branch/2 formats semantic prefixed branch and falls back when unconfigured" do
      assert Worktree.branch("w1") == "work/w1"
      assert Worktree.branch(%{worktree: nil}, %{id: "w1", title: "Fix Login"}) == "work/w1"

      assert Worktree.branch(%{worktree: %{prefix: nil}}, %{id: "w1", title: "Fix Login"}) ==
               "work/w1"

      config = %{worktree: %{prefix: "feat/"}}

      assert Worktree.branch(config, %{
               id: "0123456789abcdef",
               title: "Fix User Login & OAuth!"
             }) == "feat/fix-user-login-oauth-01234567"

      assert Worktree.branch(config, %{id: "abcdef123456", title: "   !!!"}) ==
               "feat/abcdef123456-abcdef12"

      assert Worktree.branch(config, %{id: "w1"}) == "feat/w1-w1"
    end

    test "prepare, parent inheritance, remove, and merge work with configured prefix" do
      ctx =
        setup_project("""
        [worktree]
        prefix = "agent/"
        """)

      parent_id = Id.new()
      child_id = Id.new()
      parent = insert_work(ctx.project, parent_id, title: "Parent Feature")
      child = insert_work(ctx.project, child_id, parent_id: parent_id, title: "Child Step")

      parent_path = Worktree.path(ctx.repo, parent_id)
      child_path = Worktree.path(ctx.repo, child_id)

      on_exit(fn ->
        Worktree.release_port(parent_id)
        Worktree.release_port(child_id)
      end)

      assert :ok = Worktree.prepare(ctx.project.conn, ctx.config, parent, parent_path)
      expected_parent_branch = Worktree.branch(ctx.config, parent)
      assert String.starts_with?(expected_parent_branch, "agent/parent-feature-")

      assert String.trim(git!(parent_path, ["rev-parse", "--abbrev-ref", "HEAD"])) ==
               expected_parent_branch

      File.write!(Path.join(parent_path, "parent.txt"), "from parent\n")
      commit!(parent_path, "parent commit")

      assert :ok = Worktree.prepare(ctx.project.conn, ctx.config, child, child_path)
      expected_child_branch = Worktree.branch(ctx.config, child)
      assert String.starts_with?(expected_child_branch, "agent/child-step-")

      assert String.trim(git!(child_path, ["rev-parse", "--abbrev-ref", "HEAD"])) ==
               expected_child_branch

      assert File.read!(Path.join(child_path, "parent.txt")) == "from parent\n"

      File.write!(Path.join(child_path, "child.txt"), "from child\n")
      assert :ok = Worktree.remove(child_path)
      assert :ok = Worktree.remove(parent_path)

      assert {:ok, _said} = Worktree.merge(ctx.repo, child_id)
      assert File.read!(Path.join(ctx.repo, "child.txt")) == "from child\n"
      assert File.read!(Path.join(ctx.repo, "parent.txt")) == "from parent\n"
    end
  end

  describe "port pool" do
    test "allocates deterministically without collisions, skips bound ports, and releases" do
      {p_start, p_end} = find_free_port_range(3)
      config = %{worktree: %{port_start: p_start, port_end: p_end}}

      w1 = "port-w1-" <> Id.new()
      w2 = "port-w2-" <> Id.new()
      w3 = "port-w3-" <> Id.new()
      w4 = "port-w4-" <> Id.new()

      on_exit(fn ->
        Enum.each([w1, w2, w3, w4], &Worktree.release_port/1)
      end)

      assert {:ok, nil} = Worktree.allocate_port(%{worktree: nil}, w1)
      assert %{} = Worktree.port_env(%{worktree: nil}, w1)

      # Hold one port in the range with a real TCP listener.
      {:ok, busy_socket} = :gen_tcp.listen(p_start, reuseaddr: true)

      try do
        assert {:ok, port1} = Worktree.allocate_port(config, w1)
        assert port1 in (p_start + 1)..p_end
        # Idempotent for the same work id.
        assert {:ok, ^port1} = Worktree.allocate_port(config, w1)
        assert %{"PORT" => port1_str} = Worktree.port_env(config, w1)
        assert port1_str == Integer.to_string(port1)

        assert {:ok, port2} = Worktree.allocate_port(config, w2)
        assert port2 in (p_start + 1)..p_end
        assert port2 != port1

        # Pool is now exhausted (p_start bound by OS, p_start+1 and p_start+2 assigned in ETS).
        assert {:error, {:worktree, msg}} = Worktree.allocate_port(config, w3)
        assert msg =~ "no free port"

        # Releasing w1 allows w3 to claim the freed port.
        assert :ok = Worktree.release_port(w1)
        assert {:ok, ^port1} = Worktree.allocate_port(config, w3)
      after
        :gen_tcp.close(busy_socket)
      end

      # Now p_start is free too.
      assert {:ok, ^p_start} = Worktree.allocate_port(config, w4)
    end

    test "remove/1 releases port allocated during prepare/4" do
      {p_start, p_end} = find_free_port_range(1)

      ctx =
        setup_project("""
        [worktree]
        port_start = #{p_start}
        port_end = #{p_end}
        """)

      w1 = "prep-port-1-" <> Id.new()
      w2 = "prep-port-2-" <> Id.new()
      row1 = insert_work(ctx.project, w1)
      row2 = insert_work(ctx.project, w2)
      path1 = Worktree.path(ctx.repo, w1)
      path2 = Worktree.path(ctx.repo, w2)

      on_exit(fn ->
        Worktree.release_port(w1)
        Worktree.release_port(w2)
      end)

      assert :ok = Worktree.prepare(ctx.project.conn, ctx.config, row1, path1)
      assert %{"PORT" => port_str} = Worktree.port_env(ctx.config, w1)
      assert port_str == Integer.to_string(p_start)

      # Second work fails while the single port is held by w1.
      assert {:error, {:worktree, _}} =
               Worktree.prepare(ctx.project.conn, ctx.config, row2, path2)

      refute File.dir?(path2)

      # Removing w1 frees the port so w2 succeeds.
      assert :ok = Worktree.remove(path1)
      assert :ok = Worktree.prepare(ctx.project.conn, ctx.config, row2, path2)
      assert %{"PORT" => ^port_str} = Worktree.port_env(ctx.config, w2)
      assert :ok = Worktree.remove(path2)
    end
  end

  describe "setup hook" do
    test "runs setup hook inside worktree with PORT injected" do
      {p_start, p_end} = find_free_port_range(2)

      hook_script = """
      #!/bin/sh
      set -e
      printf "port=%s work=%s pwd=%s\\n" "$PORT" "$WORK_ID" "$(pwd)" > .setup-ran
      """

      ctx =
        setup_project(
          """
          [worktree]
          setup_hook = "scripts/setup.sh"
          port_start = #{p_start}
          port_end = #{p_end}
          """,
          %{"a.txt" => "one\n", "scripts/setup.sh" => hook_script}
        )

      File.chmod!(Path.join(ctx.repo, "scripts/setup.sh"), 0o755)
      commit!(ctx.repo, "chmod hook")

      w1 = "hook-ok-" <> Id.new()
      row = insert_work(ctx.project, w1)
      path = Worktree.path(ctx.repo, w1)

      on_exit(fn -> Worktree.release_port(w1) end)

      assert :ok = Worktree.prepare(ctx.project.conn, ctx.config, row, path)
      assert %{"PORT" => port_str} = Worktree.port_env(ctx.config, w1)
      ran = File.read!(Path.join(path, ".setup-ran"))
      assert ran =~ "port=#{port_str}"
      assert ran =~ "work=#{w1}"
      assert ran =~ "pwd=#{path}"

      assert :ok = Worktree.remove(path)
    end

    test "succeeds when configured setup hook file does not exist in worktree" do
      ctx =
        setup_project("""
        [worktree]
        setup_hook = "scripts/nonexistent.sh"
        """)

      w1 = "hook-missing-" <> Id.new()
      row = insert_work(ctx.project, w1)
      path = Worktree.path(ctx.repo, w1)

      assert :ok = Worktree.prepare(ctx.project.conn, ctx.config, row, path)
      assert File.dir?(path)
      assert :ok = Worktree.remove(path)
    end

    test "fails cleanly and cleans up on non-zero exit" do
      {p_start, p_end} = find_free_port_range(1)

      hook_script = """
      #!/bin/sh
      echo "boom from hook" >&2
      exit 7
      """

      ctx =
        setup_project(
          """
          [worktree]
          setup_hook = "scripts/fail.sh"
          port_start = #{p_start}
          port_end = #{p_end}
          """,
          %{"a.txt" => "one\n", "scripts/fail.sh" => hook_script}
        )

      File.chmod!(Path.join(ctx.repo, "scripts/fail.sh"), 0o755)
      commit!(ctx.repo, "chmod fail hook")

      w1 = "hook-fail-" <> Id.new()
      row = insert_work(ctx.project, w1)
      path = Worktree.path(ctx.repo, w1)

      on_exit(fn -> Worktree.release_port(w1) end)

      assert {:error, {:worktree, reason}} =
               Worktree.prepare(ctx.project.conn, ctx.config, row, path)

      assert reason =~ "exited with status 7"
      assert reason =~ "boom from hook"
      refute File.dir?(path)

      # Port was released on failure so another work can immediately allocate it.
      other = "hook-after-fail-" <> Id.new()
      on_exit(fn -> Worktree.release_port(other) end)
      assert {:ok, ^p_start} = Worktree.allocate_port(ctx.config, other)
    end

    test "fails cleanly when setup hook exceeds timeout" do
      hook_script = """
      #!/bin/sh
      sleep 5
      """

      ctx =
        setup_project(
          """
          [worktree]
          setup_hook = "scripts/slow.sh"
          """,
          %{"a.txt" => "one\n", "scripts/slow.sh" => hook_script}
        )

      File.chmod!(Path.join(ctx.repo, "scripts/slow.sh"), 0o755)
      commit!(ctx.repo, "chmod slow hook")

      fast_config = %{ctx.config | execution: %{ctx.config.execution | timeout_ms: 150}}
      w1 = "hook-slow-" <> Id.new()
      row = insert_work(ctx.project, w1)
      path = Worktree.path(ctx.repo, w1)

      assert {:error, {:worktree, reason}} =
               Worktree.prepare(ctx.project.conn, fast_config, row, path)

      assert reason =~ "timed out"
      refute File.dir?(path)
    end
  end

  describe "batch merge" do
    test "merges clean branches, reports conflicts and errors, and keeps root clean" do
      dir = Fixtures.tmp_dir()
      repo = init_repo(dir, %{"shared.txt" => "base\n"})

      create_work_branch(repo, "work/w1", %{"f1.txt" => "one\n"})
      create_work_branch(repo, "work/w2", %{"shared.txt" => "from w2\n"})
      create_work_branch(repo, "work/w3", %{"f3.txt" => "three\n"})

      # Modify shared.txt on main so work/w2 conflicts.
      File.write!(Path.join(repo, "shared.txt"), "from main\n")
      commit!(repo, "main edit")

      assert {:ok, result} = Worktree.merge_batch(repo, ["w1", "w2", "missing", "w3"])
      assert result.merged == ["w1", "w3"]
      assert result.conflicts == [%{work_id: "w2", paths: ["shared.txt"]}]
      assert [%{work_id: "missing", reason: reason}] = result.errors
      assert is_binary(reason)

      assert File.read!(Path.join(repo, "f1.txt")) == "one\n"
      assert File.read!(Path.join(repo, "f3.txt")) == "three\n"
      assert File.read!(Path.join(repo, "shared.txt")) == "from main\n"
      assert git!(repo, ["status", "--porcelain"]) == ""
      refute File.exists?(Path.join([repo, ".git", "MERGE_HEAD"]))
    end

    test "atomic option rolls back earlier merges if a later branch conflicts" do
      dir = Fixtures.tmp_dir()
      repo = init_repo(dir, %{"shared.txt" => "base\n"})

      create_work_branch(repo, "work/w1", %{"f1.txt" => "one\n"})
      create_work_branch(repo, "work/w2", %{"shared.txt" => "from w2\n"})

      File.write!(Path.join(repo, "shared.txt"), "from main\n")
      commit!(repo, "main edit")
      head_before = String.trim(git!(repo, ["rev-parse", "HEAD"]))

      assert {:ok, result} = Worktree.merge_batch(repo, ["w1", "w2"], atomic: true)
      assert result.merged == []
      assert result.conflicts == [%{work_id: "w2", paths: ["shared.txt"]}]
      assert String.trim(git!(repo, ["rev-parse", "HEAD"])) == head_before
      refute File.exists?(Path.join(repo, "f1.txt"))
      assert git!(repo, ["status", "--porcelain"]) == ""
    end
  end

  describe "conflict inspection" do
    test "reports clean merge without modifying working tree" do
      dir = Fixtures.tmp_dir()
      repo = init_repo(dir, %{"a.txt" => "one\n"})
      create_work_branch(repo, "work/clean", %{"b.txt" => "two\n"})

      assert {:ok, report} = Worktree.inspect_conflicts(repo, "clean")
      assert report.work_id == "clean"
      assert report.branch == "work/clean"
      assert is_binary(report.base) and byte_size(report.base) == 40
      assert report.conflicted == false
      assert report.files == []
      assert git!(repo, ["status", "--porcelain"]) == ""
    end

    test "extracts structured hunks across multiple files without touching working tree" do
      dir = Fixtures.tmp_dir()

      initial = """
      header
      first-base
      middle-1
      middle-2
      middle-3
      middle-4
      second-base
      footer
      """

      repo = init_repo(dir, %{"multi.txt" => initial, "other.txt" => "alpha\n"})

      incoming_multi = """
      header
      first-incoming
      middle-1
      middle-2
      middle-3
      middle-4
      second-incoming
      footer
      """

      create_work_branch(repo, "work/c1", %{
        "multi.txt" => incoming_multi,
        "other.txt" => "beta\n",
        "clean.txt" => "added\n"
      })

      current_multi = """
      header
      first-current
      middle-1
      middle-2
      middle-3
      middle-4
      second-current
      footer
      """

      File.write!(Path.join(repo, "multi.txt"), current_multi)
      File.write!(Path.join(repo, "other.txt"), "gamma\n")
      commit!(repo, "main edits")

      assert {:ok, report} = Worktree.inspect_conflicts(repo, "c1")
      assert report.work_id == "c1"
      assert report.branch == "work/c1"
      assert report.conflicted == true

      by_path = Map.new(report.files, &{&1.path, &1.hunks})
      assert Enum.sort(Map.keys(by_path)) == ["multi.txt", "other.txt"]

      assert [h0, h1] = by_path["multi.txt"]
      assert h0.index == 0
      assert h0.current == "first-current"
      assert h0.incoming == "first-incoming"
      assert h0.raw =~ "<<<<<<<"
      assert h0.raw =~ "======="
      assert h0.raw =~ ">>>>>>>"

      assert h1.index == 1
      assert h1.current == "second-current"
      assert h1.incoming == "second-incoming"

      assert [other_hunk] = by_path["other.txt"]
      assert other_hunk.current == "gamma"
      assert other_hunk.incoming == "beta"

      # Working tree and index remain 100% clean.
      assert git!(repo, ["status", "--porcelain"]) == ""
      refute File.exists?(Path.join([repo, ".git", "MERGE_HEAD"]))
      refute File.exists?(Path.join(repo, "clean.txt"))
    end
  end

  describe "conflict resolution" do
    setup do
      dir = Fixtures.tmp_dir()

      repo =
        init_repo(dir, %{
          "keep_current.txt" => "top\nbase-a\nbottom\n",
          "keep_incoming.txt" => "base-b\n",
          "keep_both.txt" => "base-c\n",
          "custom.txt" => "base-d\n"
        })

      create_work_branch(repo, "work/r1", %{
        "keep_current.txt" => "top\nincoming-a\nbottom\n",
        "keep_incoming.txt" => "incoming-b\n",
        "keep_both.txt" => "incoming-c\n",
        "custom.txt" => "incoming-d\n",
        "bonus.txt" => "clean-addition\n"
      })

      File.write!(Path.join(repo, "keep_current.txt"), "top\ncurrent-a\nbottom\n")
      File.write!(Path.join(repo, "keep_incoming.txt"), "current-b\n")
      File.write!(Path.join(repo, "keep_both.txt"), "current-c\n")
      File.write!(Path.join(repo, "custom.txt"), "current-d\n")
      commit!(repo, "main conflicting changes")

      %{repo: repo}
    end

    test "resolves per-file current, incoming, both, and custom strategies cleanly",
         %{repo: repo} do
      resolutions = %{
        "keep_current.txt" => %{"strategy" => "current"},
        "keep_incoming.txt" => %{"strategy" => "incoming"},
        "keep_both.txt" => %{"strategy" => "both"},
        "custom.txt" => %{"strategy" => "custom", "content" => "hand-merged\n"}
      }

      assert {:ok, %{commit: sha, resolved_files: resolved}} =
               Worktree.resolve_conflict(repo, "r1", resolutions)

      assert is_binary(sha) and byte_size(sha) == 40

      assert Enum.sort(resolved) == [
               "custom.txt",
               "keep_both.txt",
               "keep_current.txt",
               "keep_incoming.txt"
             ]

      assert File.read!(Path.join(repo, "keep_current.txt")) == "top\ncurrent-a\nbottom\n"
      assert File.read!(Path.join(repo, "keep_incoming.txt")) == "incoming-b\n"
      assert File.read!(Path.join(repo, "keep_both.txt")) == "current-c\nincoming-c\n"
      assert File.read!(Path.join(repo, "custom.txt")) == "hand-merged\n"
      assert File.read!(Path.join(repo, "bonus.txt")) == "clean-addition\n"

      assert git!(repo, ["status", "--porcelain"]) == ""
      refute File.exists?(Path.join([repo, ".git", "MERGE_HEAD"]))
      assert String.trim(git!(repo, ["rev-parse", "HEAD"])) == sha
    end

    test "abort and incomplete resolutions leave root completely clean", %{repo: repo} do
      head_before = String.trim(git!(repo, ["rev-parse", "HEAD"]))

      assert {:error, {:worktree_conflict, "r1", "aborted"}} =
               Worktree.resolve_conflict(repo, "r1", "abort")

      assert git!(repo, ["status", "--porcelain"]) == ""
      refute File.exists?(Path.join([repo, ".git", "MERGE_HEAD"]))
      assert String.trim(git!(repo, ["rev-parse", "HEAD"])) == head_before

      # Missing 3 of the 4 conflicted files -> aborts cleanly.
      assert {:error, {:worktree_conflict, "r1", missing}} =
               Worktree.resolve_conflict(repo, "r1", %{
                 "keep_current.txt" => %{"strategy" => "current"}
               })

      assert Enum.sort(missing) == ["custom.txt", "keep_both.txt", "keep_incoming.txt"]
      assert git!(repo, ["status", "--porcelain"]) == ""
      refute File.exists?(Path.join([repo, ".git", "MERGE_HEAD"]))
      assert String.trim(git!(repo, ["rev-parse", "HEAD"])) == head_before
      refute File.exists?(Path.join(repo, "bonus.txt"))
    end
  end

  describe "merge tool modes" do
    test "manifest loads cleanly with mode, work_id, work_ids, and children view" do
      manifest_path = Path.expand("../../priv/tools/merge/tool.toml", __DIR__)
      assert {:ok, manifest} = Manifest.load(manifest_path)
      assert manifest.name == "merge"

      assert get_in(manifest.parameters, ["properties", "mode", "enum"]) == [
               "single",
               "batch",
               "inspect"
             ]

      assert get_in(manifest.parameters, ["properties", "work_ids", "type"]) == "array"
      assert Enum.any?(manifest.views, &(&1.key == "children"))
    end

    test "supports inspect and batch modes while preserving single mode" do
      dir = Fixtures.tmp_dir()
      repo = init_repo(dir, %{"a.txt" => "base\n"})

      create_work_branch(repo, "work/w1", %{"f1.txt" => "one\n"})
      create_work_branch(repo, "work/w2", %{"a.txt" => "w2\n"})
      create_work_branch(repo, "work/w3", %{"f3.txt" => "three\n"})

      File.write!(Path.join(repo, "a.txt"), "main\n")
      commit!(repo, "main edit")

      read_only_policy = ExecutionPolicyFixtures.policy([repo], writable: false)
      writable_policy = ExecutionPolicyFixtures.policy([repo], writable: true)

      # Inspect mode works even on a read-only policy and returns structured conflict JSON.
      inspect_input = %{
        args: %{"mode" => "inspect", "work_id" => "w2"},
        view: %{
          "own" => %{id: "p"},
          "target" => %{id: "w2", parent_id: "p", state: "done"}
        },
        roots: [repo]
      }

      assert %{"ok" => true, "output" => inspect_out} = Merge.run(inspect_input, read_only_policy)
      decoded = Jason.decode!(inspect_out)
      assert decoded["conflicted"] == true

      assert [%{"path" => "a.txt", "hunks" => [%{"current" => "main", "incoming" => "w2"}]}] =
               decoded["files"]

      # Batch mode merges clean children and reports conflicts in JSON.
      batch_input = %{
        args: %{"mode" => "batch", "work_ids" => ["w1", "w2", "w3"]},
        view: %{
          "own" => %{id: "p"},
          "children" => [
            %{id: "w1", parent_id: "p", state: "done"},
            %{id: "w2", parent_id: "p", state: "done"},
            %{id: "w3", parent_id: "p", state: "done"}
          ]
        },
        roots: [repo]
      }

      assert %{"ok" => false, "output" => "the workspace is not writable"} =
               Merge.run(batch_input, read_only_policy)

      assert %{"ok" => false, "output" => batch_out} = Merge.run(batch_input, writable_policy)
      summary = Jason.decode!(batch_out)
      assert summary["merged"] == ["w1", "w3"]
      assert summary["conflicts"] == [%{"work_id" => "w2", "paths" => ["a.txt"]}]
      assert summary["errors"] == []
      assert git!(repo, ["status", "--porcelain"]) == ""
    end
  end
end
