defmodule Omunculus.ArtifactsTtlTest do
  use ExUnit.Case, async: true

  alias Omunculus.{Artifacts, Attachments, Config, Fixtures, Id, Store}
  alias Omunculus.Artifacts.GC
  alias Omunculus.Store.Actions.Contract
  alias Omunculus.Store.Query
  alias Omunculus.Tool.Manifest
  alias Omunculus.Tools.{Out, PutArtifact}

  setup do
    dir = Fixtures.tmp_dir()

    Fixtures.write_config(
      dir,
      """
      [agents.concierge]
      depth = 0
      text = "c"

      [store]
      path = "s.sqlite3"
      attachments = "files"
      attachment_bytes = 1024
      temp_ttl_days = 7
      """
    )

    {:ok, config} = Config.load(Fixtures.config_path(dir))
    {:ok, conn} = Store.open(":memory:")
    on_exit(fn -> Store.close(conn) end)

    %{
      dir: dir,
      config: config,
      config_path: Fixtures.config_path(dir),
      store: config.store,
      conn: conn
    }
  end

  defp insert_event(conn, type, body, at) do
    id = Id.new()

    :ok =
      Query.insert(conn, :events, %{
        id: id,
        sequence: System.unique_integer([:positive, :monotonic]),
        type: type,
        body: Jason.encode!(body),
        at: at
      })

    id
  end

  defp put_artifact_event(conn, store, name, content, at, retention \\ :omit) do
    opts = if retention == :omit, do: [], else: [retention: retention]
    {:ok, meta} = Artifacts.put(store, name, "report", "text/plain", content, opts)

    body =
      meta
      |> Map.merge(%{"kind" => "report", "version" => 1, "tool" => "put_artifact"})

    body = if retention == :omit, do: body, else: Map.put(body, "retention", retention)
    insert_event(conn, "artifact", body, at)
    meta["sha256"]
  end

  defp put_attachment_blob(store, name, content) do
    {:ok, meta} = Attachments.put(store, name, "text/plain", content)
    meta
  end

  defp blob_exists?(store, sha256) do
    match?({:ok, _path}, Attachments.path(store, sha256))
  end

  describe "Artifacts retention helpers" do
    test "validates retention values and defaults absent/nil retention to saved" do
      assert Artifacts.retentions() == ["saved", "temp"]
      assert Artifacts.valid_retention?("saved")
      assert Artifacts.valid_retention?("temp")
      refute Artifacts.valid_retention?(nil)
      refute Artifacts.valid_retention?("")
      refute Artifacts.valid_retention?("SAVED")
      refute Artifacts.valid_retention?("ephemeral")
      refute Artifacts.valid_retention?(123)

      assert :ok == Artifacts.validate_retention(nil)
      assert :ok == Artifacts.validate_retention("saved")
      assert :ok == Artifacts.validate_retention("temp")
      assert {:error, {:artifact, {:invalid, :retention}}} = Artifacts.validate_retention("bad")

      assert Artifacts.retention_of(%{"retention" => "saved"}) == "saved"
      assert Artifacts.retention_of(%{"retention" => "temp"}) == "temp"
      assert Artifacts.retention_of(%{retention: "temp"}) == "temp"
      assert Artifacts.retention_of(%{"retention" => nil}) == "saved"
      assert Artifacts.retention_of(%{}) == "saved"
      assert Artifacts.retention_of(nil) == "saved"
      assert Artifacts.retention_of("temp") == "temp"
      assert Artifacts.retention_of("saved") == "saved"
    end

    test "preserves optional retention on put/6 and validates on check/8", %{store: store} do
      assert {:ok, legacy} = Artifacts.put(store, "a.txt", "note", "text/plain", "hello")
      refute Map.has_key?(legacy, "retention")
      assert Artifacts.retention_of(legacy) == "saved"

      assert {:ok, temp_meta} =
               Artifacts.put(store, "b.txt", "note", "text/plain", "scratch", retention: "temp")

      assert temp_meta["retention"] == "temp"
      assert Artifacts.retention_of(temp_meta) == "temp"

      assert {:ok, saved_meta} =
               Artifacts.put(store, "c.txt", "note", "text/plain", "final", retention: "saved")

      assert saved_meta["retention"] == "saved"

      assert {:error, {:artifact, {:invalid, :retention}}} =
               Artifacts.put(store, "d.txt", "note", "text/plain", "x", retention: "never")

      assert :ok == Artifacts.check(store, [], "a.txt", "note", "text/plain", 5, nil, nil)
      assert :ok == Artifacts.check(store, [], "a.txt", "note", "text/plain", 5, nil, "saved")
      assert :ok == Artifacts.check(store, [], "a.txt", "note", "text/plain", 5, nil, "temp")

      assert {:error, {:artifact, {:invalid, :retention}}} =
               Artifacts.check(store, [], "a.txt", "note", "text/plain", 5, nil, "bad")
    end
  end

  describe "put_artifact retention schema and tool behavior" do
    test "tool.toml declares optional retention enum parameter" do
      path = Path.join([Fixtures.package_tools(), "put_artifact", "tool.toml"])
      assert {:ok, %Manifest{} = manifest} = Manifest.load(path)
      refute "retention" in Map.get(manifest.parameters, "required", [])

      retention_schema = get_in(manifest.parameters, ["properties", "retention"])
      assert retention_schema["type"] == "string"
      assert retention_schema["enum"] == ["saved", "temp"]
      assert retention_schema["description"] =~ "saved"
      assert retention_schema["description"] =~ "temp"
      assert retention_schema["description"] =~ "temp_ttl_days"
    end

    test "accepts saved and temp, omits retention when absent, and rejects invalid values",
         %{config_path: config_path} do
      put = &PutArtifact.run(%{args: &1, view: %{}, config_path: config_path})

      base_args = %{
        "name" => "draft",
        "kind" => "note",
        "content" => "body",
        "media_type" => "text/plain"
      }

      assert %{"ok" => true, "emit" => [emit_saved]} =
               put.(Map.put(base_args, "retention", "saved"))

      assert emit_saved["type"] == "artifact"
      assert emit_saved["body"]["retention"] == "saved"
      assert :ok == Contract.validate(emit_saved)

      assert %{"ok" => true, "emit" => [emit_temp]} =
               put.(Map.put(base_args, "retention", "temp"))

      assert emit_temp["type"] == "artifact"
      assert emit_temp["body"]["retention"] == "temp"
      assert :ok == Contract.validate(emit_temp)

      assert %{"ok" => true, "emit" => [emit_omitted]} = put.(base_args)
      refute Map.has_key?(emit_omitted["body"], "retention")
      assert :ok == Contract.validate(emit_omitted)

      for bad <- ["ephemeral", "", "SAVED", "TEMP", 42, true] do
        assert put.(Map.put(base_args, "retention", bad)) ==
                 Out.fail("retention must be saved or temp")
      end
    end

    test "allows promoting identical content from temp to saved", %{config_path: config_path} do
      content = "promote me"
      sha256 = :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

      view = %{
        "artifacts" => [
          %{
            "name" => "brief",
            "kind" => "brief",
            "version" => 1,
            "media_type" => "text/plain",
            "sha256" => sha256,
            "retention" => "temp"
          }
        ]
      }

      args = %{
        "name" => "brief",
        "kind" => "brief",
        "content" => content,
        "media_type" => "text/plain"
      }

      assert %{"ok" => true, "emit" => []} =
               PutArtifact.run(%{
                 args: Map.put(args, "retention", "temp"),
                 view: view,
                 config_path: config_path
               })

      assert %{
               "ok" => true,
               "output" => "put brief version 2",
               "emit" => [%{"type" => "artifact", "body" => %{"retention" => "saved"}}]
             } =
               PutArtifact.run(%{
                 args: Map.put(args, "retention", "saved"),
                 view: view,
                 config_path: config_path
               })
    end
  end

  describe "GC.sweep/3" do
    test "no-ops when temp_ttl_days or attachments is nil", %{conn: conn, config: config} do
      now = ~U[2026-06-15 12:00:00Z]

      sha =
        put_artifact_event(
          conn,
          config.store,
          "old.txt",
          "temp-data",
          "2026-01-01T00:00:00Z",
          "temp"
        )

      no_ttl = %{config | store: %{config.store | temp_ttl_days: nil}}

      assert {:ok, %{expired_artifacts: 0, deleted_blobs: 0, kept_shared_blobs: 0}} =
               GC.sweep(conn, no_ttl, now: now)

      assert blob_exists?(config.store, sha)

      no_dir = %{config | store: %{config.store | attachments: nil}}

      assert {:ok, %{expired_artifacts: 0, deleted_blobs: 0, kept_shared_blobs: 0}} =
               GC.sweep(conn, no_dir, now: now)

      assert blob_exists?(config.store, sha)
    end

    test "deletes expired temp blobs while keeping unexpired temp, saved, and legacy blobs",
         %{conn: conn, config: config, store: store} do
      now = ~U[2026-06-15 12:00:00Z]

      # Expired temp (10 days old > 7 day TTL)
      expired_sha =
        put_artifact_event(
          conn,
          store,
          "expired.txt",
          "expired-temp",
          "2026-06-05T11:59:59Z",
          "temp"
        )

      # Unexpired temp (3 days old < 7 day TTL)
      fresh_sha =
        put_artifact_event(
          conn,
          store,
          "fresh.txt",
          "fresh-temp",
          "2026-06-12T12:00:00Z",
          "temp"
        )

      # Explicit saved (30 days old — must NEVER be deleted)
      saved_sha =
        put_artifact_event(
          conn,
          store,
          "final.txt",
          "saved-deliverable",
          "2026-05-16T00:00:00Z",
          "saved"
        )

      # Legacy artifact without retention field (60 days old — defaults to saved, NEVER deleted)
      legacy_sha =
        put_artifact_event(
          conn,
          store,
          "legacy.txt",
          "legacy-deliverable",
          "2026-04-16T00:00:00Z",
          :omit
        )

      {:ok, events_before} = Store.replay(conn, :project)

      assert {:ok, %{expired_artifacts: 1, deleted_blobs: 1, kept_shared_blobs: 0}} =
               GC.sweep(conn, config, now: now)

      refute blob_exists?(store, expired_sha)
      assert blob_exists?(store, fresh_sha)
      assert blob_exists?(store, saved_sha)
      assert blob_exists?(store, legacy_sha)

      # Append-only events table is untouched.
      {:ok, events_after} = Store.replay(conn, :project)
      assert events_after == events_before

      # Second sweep is idempotent (already-removed blob is not double-counted as deleted).
      assert {:ok, %{expired_artifacts: 1, deleted_blobs: 0, kept_shared_blobs: 0}} =
               GC.sweep(conn, config, now: now)
    end

    test "never deletes blobs shared with saved artifacts, unexpired temp, or attachments",
         %{conn: conn, config: config, store: store} do
      now = ~U[2026-06-15 12:00:00Z]
      old_at = "2026-06-01T00:00:00Z"
      fresh_at = "2026-06-14T00:00:00Z"

      # 1. Shared between expired temp and explicit saved artifact
      shared_saved_sha =
        put_artifact_event(conn, store, "t1.txt", "shared-with-saved", old_at, "temp")

      ^shared_saved_sha =
        put_artifact_event(conn, store, "s1.txt", "shared-with-saved", old_at, "saved")

      # 2. Shared between expired temp and legacy (nil-retention) artifact
      shared_legacy_sha =
        put_artifact_event(conn, store, "t2.txt", "shared-with-legacy", old_at, "temp")

      ^shared_legacy_sha =
        put_artifact_event(conn, store, "l1.txt", "shared-with-legacy", old_at, :omit)

      # 3. Shared between expired temp and unexpired temp artifact
      shared_fresh_sha =
        put_artifact_event(conn, store, "t3.txt", "shared-with-fresh", old_at, "temp")

      ^shared_fresh_sha =
        put_artifact_event(conn, store, "t3b.txt", "shared-with-fresh", fresh_at, "temp")

      # 4. Shared between expired temp and a conversation attach event
      attach_meta = put_attachment_blob(store, "clip.txt", "shared-with-attach")

      shared_attach_sha =
        put_artifact_event(conn, store, "t4.txt", "shared-with-attach", old_at, "temp")

      assert shared_attach_sha == attach_meta["sha256"]
      insert_event(conn, "attach", %{"attachments" => [attach_meta]}, old_at)

      # 5. Shared between expired temp and a conversation prompt event
      prompt_meta = put_attachment_blob(store, "upload.txt", "shared-with-prompt")

      shared_prompt_sha =
        put_artifact_event(conn, store, "t5.txt", "shared-with-prompt", old_at, "temp")

      assert shared_prompt_sha == prompt_meta["sha256"]
      insert_event(conn, "prompt", %{"message" => "see", "attachments" => [prompt_meta]}, old_at)

      # 6. Shared between expired temp and a reply event
      reply_meta = put_attachment_blob(store, "proof.txt", "shared-with-reply")

      shared_reply_sha =
        put_artifact_event(conn, store, "t6.txt", "shared-with-reply", old_at, "temp")

      assert shared_reply_sha == reply_meta["sha256"]
      insert_event(conn, "reply", %{"body" => "ok", "attachments" => [reply_meta]}, old_at)

      # 7. Unshared expired temp referenced twice (should delete blob once)
      unshared_sha = put_artifact_event(conn, store, "u1.txt", "only-expired", old_at, "temp")
      ^unshared_sha = put_artifact_event(conn, store, "u2.txt", "only-expired", old_at, "temp")

      assert {:ok, %{expired_artifacts: 8, deleted_blobs: 1, kept_shared_blobs: 6}} =
               GC.sweep(conn, config, now: now)

      assert blob_exists?(store, shared_saved_sha)
      assert blob_exists?(store, shared_legacy_sha)
      assert blob_exists?(store, shared_fresh_sha)
      assert blob_exists?(store, shared_attach_sha)
      assert blob_exists?(store, shared_prompt_sha)
      assert blob_exists?(store, shared_reply_sha)
      refute blob_exists?(store, unshared_sha)
    end
  end
end
