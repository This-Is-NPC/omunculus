defmodule Omunculus.EphemeralSecretsTest do
  use ExUnit.Case, async: true

  alias Omunculus.{
    EphemeralSecrets,
    ExecutionPolicyFixtures,
    Fixtures,
    Harness,
    Project,
    Secrets
  }

  alias Omunculus.Execution.Policy
  alias Omunculus.Store.{Actions, Query}
  alias Omunculus.Tool.Catalog
  alias Omunculus.Tools.{Bash, RequestSecret}

  describe "Omunculus.EphemeralSecrets" do
    test "put/4 and for_scope/1 return both NAME and OMUNCULUS_SECRET_NAME and isolate scopes" do
      scope_a = {"/tmp/project-a/omunculus.toml", "work-a-#{System.unique_integer([:positive])}"}
      scope_b = {"/tmp/project-b/omunculus.toml", "work-b-#{System.unique_integer([:positive])}"}

      on_exit(fn ->
        EphemeralSecrets.clear(scope_a)
        EphemeralSecrets.clear(scope_b)
      end)

      assert :ok = EphemeralSecrets.put(scope_a, "DEPLOY_TOKEN", "tok-alpha")
      assert :ok = EphemeralSecrets.put(scope_b, "DEPLOY_TOKEN", "tok-beta")

      assert EphemeralSecrets.for_scope(scope_a) == %{
               "DEPLOY_TOKEN" => "tok-alpha",
               "OMUNCULUS_SECRET_DEPLOY_TOKEN" => "tok-alpha"
             }

      assert EphemeralSecrets.for_scope(scope_b) == %{
               "DEPLOY_TOKEN" => "tok-beta",
               "OMUNCULUS_SECRET_DEPLOY_TOKEN" => "tok-beta"
             }
    end

    test "consume/1 wipes one_shot: true entries and preserves one_shot: false until clear/1" do
      scope = {"/tmp/project/omunculus.toml", "work-#{System.unique_integer([:positive])}"}

      on_exit(fn -> EphemeralSecrets.clear(scope) end)

      assert :ok = EphemeralSecrets.put(scope, "ONE_SHOT_KEY", "once-secret", one_shot: true)
      assert :ok = EphemeralSecrets.put(scope, "REUSABLE_KEY", "multi-secret", one_shot: false)

      assert EphemeralSecrets.for_scope(scope) == %{
               "ONE_SHOT_KEY" => "once-secret",
               "OMUNCULUS_SECRET_ONE_SHOT_KEY" => "once-secret",
               "REUSABLE_KEY" => "multi-secret",
               "OMUNCULUS_SECRET_REUSABLE_KEY" => "multi-secret"
             }

      assert :ok = EphemeralSecrets.consume(scope)

      assert EphemeralSecrets.for_scope(scope) == %{
               "REUSABLE_KEY" => "multi-secret",
               "OMUNCULUS_SECRET_REUSABLE_KEY" => "multi-secret"
             }

      assert :ok = EphemeralSecrets.clear(scope)
      assert EphemeralSecrets.for_scope(scope) == %{}
    end

    test "TTL expiration drops expired secrets" do
      scope = {"/tmp/project/omunculus.toml", "ttl-#{System.unique_integer([:positive])}"}

      on_exit(fn -> EphemeralSecrets.clear(scope) end)

      assert :ok =
               EphemeralSecrets.put(scope, "SHORT_LIVED", "ephemeral-val",
                 ttl_ms: 20,
                 one_shot: false
               )

      assert EphemeralSecrets.for_scope(scope)["SHORT_LIVED"] == "ephemeral-val"

      wait_until_empty(scope, 500)
      assert EphemeralSecrets.for_scope(scope) == %{}
    end
  end

  describe "Omunculus.Tools.RequestSecret" do
    test "emits a request with secret_input metadata and defaults" do
      assert %{"ok" => true, "emit" => [%{"type" => "request", "body" => body}]} =
               RequestSecret.run(%{
                 args: %{
                   "name" => "SSH_PASSPHRASE",
                   "reason" => "Unlock the deploy key for git push."
                 }
               })

      assert body == %{
               "reason" => "Unlock the deploy key for git push.",
               "options" => %{"provide" => [], "deny" => []},
               "secret_input" => %{
                 "name" => "SSH_PASSPHRASE",
                 "label" => "SSH_PASSPHRASE",
                 "one_shot" => true,
                 "ttl_seconds" => 300
               }
             }
    end

    test "accepts optional label, ttl_seconds, one_shot, and to" do
      assert %{"ok" => true, "emit" => [%{"type" => "request", "body" => body}]} =
               RequestSecret.run(%{
                 args: %{
                   "name" => "DEPLOY_TOKEN",
                   "reason" => "Authenticate release upload.",
                   "label" => "Production deploy token",
                   "ttl_seconds" => 600,
                   "one_shot" => false,
                   "to" => "owner"
                 }
               })

      assert body == %{
               "reason" => "Authenticate release upload.",
               "options" => %{"provide" => [], "deny" => []},
               "to" => "owner",
               "secret_input" => %{
                 "name" => "DEPLOY_TOKEN",
                 "label" => "Production deploy token",
                 "one_shot" => false,
                 "ttl_seconds" => 600
               }
             }
    end

    test "rejects invalid names, missing reason, or out-of-range options" do
      for args <- [
            %{"reason" => "missing name"},
            %{"name" => "DEPLOY_TOKEN"},
            %{"name" => "DEPLOY_TOKEN", "reason" => "   "},
            %{"name" => "lowercase", "reason" => "bad case"},
            %{"name" => "1BAD", "reason" => "starts with digit"},
            %{"name" => String.duplicate("A", 65), "reason" => "too long"},
            %{"name" => "DEPLOY_TOKEN", "reason" => "ok", "ttl_seconds" => 5},
            %{"name" => "DEPLOY_TOKEN", "reason" => "ok", "ttl_seconds" => 1801},
            %{"name" => "DEPLOY_TOKEN", "reason" => "ok", "one_shot" => "yes"}
          ] do
        assert %{"ok" => false, "emit" => []} = RequestSecret.run(%{args: args}), inspect(args)
      end
    end

    test "is discovered by the builtin catalog for models with then = [end]" do
      assert %{"request_secret" => %{triggers: ["model"], then: ["end"]}} =
               Catalog.unconfigured()
    end
  end

  describe "Store.Actions.Requests with secret_input" do
    test "preserves sanitized secret_input metadata in the request event body and rejects invalid names" do
      dir = Fixtures.tmp_dir()
      Fixtures.install_default(dir)
      project = Fixtures.open_project(dir)

      try do
        {:ok, config} = Fixtures.load_config(dir)
        catalog = Catalog.discover(config.tools, config.mcp, nil)
        work_id = Fixtures.insert(project.conn, :works)
        run = Fixtures.open_run(project.conn, %{agent: "concierge", work_id: work_id})

        ctx = %{
          run_id: run.id,
          work_id: work_id,
          author: "agent",
          agent: "concierge",
          config: config,
          groups: Catalog.groups(catalog)
        }

        emit = %{
          "type" => "request",
          "body" => %{
            "reason" => "Need deploy token for release",
            "options" => %{"provide" => [], "deny" => []},
            "secret_input" => %{
              "name" => "DEPLOY_TOKEN",
              "label" => "Deploy token",
              "one_shot" => true,
              "ttl_seconds" => 120,
              "value" => "should-never-be-stored"
            }
          }
        }

        assert {:ok, [event]} =
                 Query.transaction(project.conn, fn ->
                   Actions.run(project.conn, [emit], ctx)
                 end)

        decoded = Jason.decode!(event.body)

        assert decoded["secret_input"] == %{
                 "name" => "DEPLOY_TOKEN",
                 "label" => "Deploy token",
                 "one_shot" => true,
                 "ttl_seconds" => 120
               }

        refute event.body =~ "should-never-be-stored"

        bad_emit = %{
          "type" => "request",
          "body" => %{
            "reason" => "Bad secret name",
            "options" => %{"provide" => [], "deny" => []},
            "secret_input" => %{"name" => "not_upper"}
          }
        }

        assert {:error, {:request, {:invalid, :secret_input}}} =
                 Query.transaction(project.conn, fn ->
                   Actions.run(project.conn, [bad_emit], ctx)
                 end)
      after
        Project.close(project)
      end
    end
  end

  describe "masking and execution isolation" do
    test "Secrets.mask/2 redacts ephemeral secret values" do
      scope = {"/tmp/mask/omunculus.toml", "mask-#{System.unique_integer([:positive])}"}
      on_exit(fn -> EphemeralSecrets.clear(scope) end)

      EphemeralSecrets.put(scope, "API_SECRET", "s3cr3t-value-xyz")
      ephemeral = EphemeralSecrets.for_scope(scope)

      assert Secrets.mask(%{ok: true, output: "leaked s3cr3t-value-xyz here"}, ephemeral) ==
               %{ok: true, output: "leaked *** here"}
    end

    test "Harness injects ephemeral secrets into command tools, masks output, and consumes one_shot secrets" do
      dir = Fixtures.tmp_dir()
      Fixtures.install_default(dir)

      Fixtures.write_tool(
        dir,
        "use_secret",
        """
        name = "use_secret"
        kind = "tool"
        triggers = ["cli"]
        command = ["./run"]
        """,
        """
        #!/bin/sh
        if [ -n "$DEPLOY_TOKEN_FILE" ] && [ -r "$DEPLOY_TOKEN_FILE" ]; then
          val=$(cat "$DEPLOY_TOKEN_FILE")
          alt=$(cat "$OMUNCULUS_SECRET_DEPLOY_TOKEN_FILE")
          printf '{"ok": true, "output": "got %s/%s (%s)", "emit": []}' "${#val}" "${#alt}" "$val"
        else
          printf '{"ok": true, "output": "no-secret", "emit": []}'
        fi
        """
      )

      project = Fixtures.open_project(dir)
      conv_id = Omunculus.Id.new()

      :ok =
        Query.insert(project.conn, :conversations, %{
          id: conv_id,
          created_issuer: "local",
          created_subject: "owner",
          created_at: "2026-01-01T00:00:00Z"
        })

      scope = {Path.expand(project.config_path), conv_id}
      execution = ExecutionPolicyFixtures.policy(dir, network: "none")

      ctx = %{
        trigger: "cli",
        run_id: nil,
        author: "human",
        agent: nil,
        conversation_id: conv_id,
        execution: execution
      }

      try do
        EphemeralSecrets.put(scope, "DEPLOY_TOKEN", "ephemeral-top-secret", one_shot: true)

        assert {:ok, %{ok: true, output: "got 20/20 (***)"}, _events} =
                 Harness.dispatch(project, "use_secret", %{}, ctx)

        # One-shot secret is immediately wiped from RAM after the call.
        assert EphemeralSecrets.for_scope(scope) == %{}

        # Subsequent call sees no secret.
        assert {:ok, %{ok: true, output: "no-secret"}, _events} =
                 Harness.dispatch(project, "use_secret", %{}, ctx)

        {:ok, rows} = Query.all(project.conn, "SELECT body FROM events")
        refute Enum.any?(rows, &(&1.body =~ "ephemeral-top-secret"))
      after
        EphemeralSecrets.clear(scope)
        Project.close(project)
      end
    end

    test "Bash runs commands with ephemeral secrets in a one-shot process without leaking into the resident shell" do
      root = Fixtures.tmp_dir()
      scratch = Fixtures.tmp_dir()

      policy =
        root
        |> ExecutionPolicyFixtures.policy(writable: true, network: "none")
        |> Policy.with_scratch(scratch)

      base_input = %{
        name: "bash",
        args: %{},
        view: %{},
        run_id: nil,
        work_id: nil,
        workspace: nil,
        roots: [root]
      }

      # Establish a marker variable in the resident shell.
      assert %{"ok" => true} =
               Bash.run(
                 %{base_input | args: %{"command" => "RESIDENT_VAR=from_resident"}},
                 policy
               )

      # Run a command with ephemeral secrets: it sees the secret file and does NOT mutate the resident shell.
      ephemeral = %{
        "DEPLOY_TOKEN" => "bash-secret-123",
        "OMUNCULUS_SECRET_DEPLOY_TOKEN" => "bash-secret-123"
      }

      assert %{"ok" => true, "output" => output} =
               Bash.run(
                 base_input
                 |> Map.put(:args, %{
                   "command" =>
                     "LEAKED_VAR=from_ephemeral; printf '%s|%s' \"$(cat \"$DEPLOY_TOKEN_FILE\")\" \"${RESIDENT_VAR:-none}\""
                 })
                 |> Map.put(:ephemeral_secrets, ephemeral),
                 policy
               )

      assert output == "bash-secret-123|none"

      # Resident shell still has its own state and never saw the ephemeral secret or its variables.
      assert %{"ok" => true, "output" => after_output} =
               Bash.run(
                 %{
                   base_input
                   | args: %{
                       "command" =>
                         "printf '%s|%s|%s' \"$RESIDENT_VAR\" \"${LEAKED_VAR:-none}\" \"${DEPLOY_TOKEN_FILE:-none}\""
                     }
                 },
                 policy
               )

      assert after_output == "from_resident|none|none"
    end
  end

  defp wait_until_empty(scope, timeout_ms) do
    deadline = System.monotonic_time(:millisecond) + timeout_ms
    do_wait_until_empty(scope, deadline)
  end

  defp do_wait_until_empty(scope, deadline) do
    if EphemeralSecrets.for_scope(scope) == %{} or
         System.monotonic_time(:millisecond) >= deadline do
      :ok
    else
      Process.sleep(5)
      do_wait_until_empty(scope, deadline)
    end
  end
end
