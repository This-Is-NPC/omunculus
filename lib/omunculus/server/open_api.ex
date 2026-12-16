defmodule Omunculus.Server.OpenAPI do
  @moduledoc "Builds the OpenAPI document from the HTTP router's route declarations."

  alias Omunculus.Maps

  @operations %{
    health: %{summary: "Check server health", status: 200, response: :health, public: true},
    openapi: %{
      summary: "Read the OpenAPI document",
      status: 200,
      response: :openapi,
      public: true
    },
    identity: %{summary: "Read the token principal", status: 200, response: "Principal"},
    local_command: %{
      summary: "Run a tool on the local socket's project as the local user",
      status: 200,
      response: "CommandOutput",
      request: "LocalCommand"
    },
    register_project: %{
      summary:
        "Add a project to the running server and its registry, on a local socket or for a configured service admin",
      status: 201,
      response: "RegisteredProject",
      request: "RegisterProject"
    },
    list_project_presets: %{
      summary:
        "List bundled project presets available on a local socket or for a configured service admin",
      status: 200,
      response: "ProjectPresets"
    },
    list_github_repos: %{
      summary:
        "Optionally list GitHub repositories from an authenticated host gh CLI on a local socket",
      status: 200,
      response: "GitHubRepos"
    },
    create_project: %{
      summary:
        "Scaffold or clone a project into a folder, bootstrap access, and register it live on a local socket or for a configured service admin",
      status: 201,
      response: "CreatedProject",
      request: "CreateProject"
    },
    bootstrap_access: %{
      summary: "Seed the first administrator of the local socket's project",
      status: 200,
      response: "Bootstrapped",
      request: "Principal"
    },
    bootstrap_project_access: %{
      summary:
        "Seed the first administrator of a named project, on a local socket or for a configured service admin",
      status: 200,
      response: "Bootstrapped",
      request: "Principal"
    },
    create_conversation: %{
      summary: "Create a conversation",
      status: 201,
      response: "CreatedConversation",
      request: "CreateConversation",
      idempotent: true
    },
    list_projects: %{
      summary: "List the projects you see: on a local socket every project with its socket",
      status: 200,
      response: "Projects"
    },
    list_conversations: %{
      summary: "List visible conversations",
      status: 200,
      response: "Conversations"
    },
    list_read_marks: %{
      summary: "List your read marks on conversations you may read",
      status: 200,
      response: "ReadMarks"
    },
    list_works: %{
      summary: "List the works of the conversations you may read",
      status: 200,
      response: "Works",
      states: true
    },
    list_project_artifacts: %{
      summary: "List artifacts of the conversations you may read",
      status: 200,
      response: "Artifacts"
    },
    list_project_runs: %{
      summary: "List runs of the conversations you may read",
      status: 200,
      response: "Runs"
    },
    list_project_requests: %{
      summary: "List requests of the conversations you may read",
      status: 200,
      response: "Requests"
    },
    provide_request_secret: %{
      summary: "Provide an ephemeral secret in memory for a pending secret_input request",
      status: 200,
      response: "ProvideSecretResponse",
      request: "ProvideSecretRequest"
    },
    list_capabilities: %{
      summary: "List the project capabilities you hold",
      status: 200,
      response: "Capabilities"
    },
    revert_work: %{
      summary: "Put back the files a work changed, in the workspace it ran in",
      status: 202,
      response: "Accepted",
      idempotent: true
    },
    project_stream: %{
      summary: "Subscribe to later events of the conversations you may read",
      status: 101,
      response: :stream,
      cursor: true
    },
    get_conversation: %{summary: "Read a conversation", status: 200, response: "Conversation"},
    get_read_mark: %{
      summary: "Read your read mark on a conversation",
      status: 200,
      response: "ReadMark"
    },
    put_read_mark: %{
      summary: "Set your read mark on a conversation",
      status: 200,
      response: "ReadMark",
      request: "PutReadMark"
    },
    snapshot: %{summary: "Read a conversation snapshot", status: 200, response: "Snapshot"},
    list_items: %{summary: "List conversation resources", status: 200, response: "Items"},
    events: %{
      summary: "Read later conversation events",
      status: 200,
      response: "Events",
      cursor: true
    },
    stream: %{
      summary: "Subscribe to later conversation events",
      status: 101,
      response: :stream,
      cursor: true
    },
    get_attachment: %{
      summary: "Read a file attached in a conversation",
      status: 200,
      response: :file
    },
    list_artifacts: %{
      summary: "List the artifacts of a conversation with their versions",
      status: 200,
      response: "Artifacts"
    },
    get_artifact_version: %{
      summary: "Read the content of a version of an artifact",
      status: 200,
      response: :file
    },
    get_agent_image: %{
      summary: "Read an agent's image",
      status: 200,
      response: :file
    },
    send_message: %{
      summary: "Send a message",
      status: 202,
      response: "Accepted",
      request: "SendMessage",
      idempotent: true
    },
    create_request: %{
      summary: "Ask a question or decision",
      status: 202,
      response: "Accepted",
      request: "CreateRequest",
      idempotent: true
    },
    escalate_requests: %{
      summary: "Escalate received requests",
      status: 202,
      response: "Accepted",
      request: "EscalateRequests",
      idempotent: true
    },
    reply_request: %{
      summary: "Reply to a request",
      status: 202,
      response: "Accepted",
      request: "ReplyRequest",
      idempotent: true
    },
    comment: %{
      summary: "Comment on a resource",
      status: 202,
      response: "Accepted",
      request: "Comment",
      idempotent: true
    },
    read_inbox: %{
      summary: "Mark an inbox item read",
      status: 202,
      response: "Accepted",
      idempotent: true
    },
    put_project_member: %{
      summary: "Assign a project member",
      status: 200,
      response: "Updated",
      request: "Membership"
    },
    list_project_members: %{
      summary: "List the project's members",
      status: 200,
      response: "Members"
    },
    list_jobs: %{
      summary: "List the jobs you may read, each with its totals and next fire",
      status: 200,
      response: "Jobs"
    },
    create_job: %{
      summary: "Create a scheduled job; needs job.create",
      status: 202,
      response: "Accepted",
      request: "JobWrite",
      idempotent: true
    },
    preview_job: %{
      summary:
        "Preview a job before it exists: its next three fires and an estimate of what a fire costs from the target's recent fires or runs; needs job.create",
      status: 200,
      response: "JobPreview",
      request: "JobPreviewRequest"
    },
    list_job_messages: %{
      summary:
        "List, newest first, the messages jobs deliver to you as their owner: the Inbox of a mailbox, each from its job",
      status: 200,
      response: "JobMessages"
    },
    job_messages: %{
      summary: "Read the thread of a job: one message for each fire that delivered a reply",
      status: 200,
      response: "JobMessages"
    },
    get_job: %{summary: "Read a job by its name or id", status: 200, response: "Job"},
    job_history: %{
      summary: "Read the newest events of a job: changes, state moves and fires",
      status: 200,
      response: "JobEvents",
      limit: true
    },
    job_action: %{
      summary:
        "Change a job: edit, duplicate, pause, resume, run or archive, or mark its thread read; needs job.manage, job.create for duplicate",
      status: 202,
      response: "Accepted",
      request: "JobWrite",
      idempotent: true
    },
    get_usage: %{
      summary:
        "Read the tokens and cost of the project's model replies, per agent and per work; with conversation, of that conversation's",
      status: 200,
      response: "Usage",
      conversation: true
    },
    get_config: %{
      summary: "Read the project's config index, or all of it with whole=true",
      status: 200,
      response: "ConfigView",
      whole: true
    },
    get_config_section: %{
      summary: "Read one section of the project's config",
      status: 200,
      response: "ConfigView"
    },
    get_config_item: %{
      summary: "Read one item of the project's config",
      status: 200,
      response: "ConfigView"
    },
    put_config_table: %{
      summary: "Write the policy, access or mcp table of the project's config",
      status: 200,
      response: "Updated",
      request: "ConfigWrite"
    },
    put_config_item: %{
      summary: "Write one item of the project's config, or rename it with from",
      status: 200,
      response: "Updated",
      request: "ConfigWrite"
    },
    delete_config_table: %{
      summary: "Remove the policy, access or mcp table of the project's config",
      status: 200,
      response: "Updated",
      revision: true
    },
    delete_config_item: %{
      summary: "Remove one item of the project's config",
      status: 200,
      response: "Updated",
      revision: true
    },
    remove_project_member: %{summary: "Remove a project member", status: 200, response: "Removed"},
    put_conversation_member: %{
      summary: "Assign a conversation member",
      status: 200,
      response: "Updated",
      request: "Membership"
    },
    remove_conversation_member: %{
      summary: "Remove a conversation member",
      status: 200,
      response: "Removed"
    },
    stop_run: %{
      summary: "Stop an active run",
      status: 200,
      response: "StoppedRun"
    },
    project_resources: %{
      summary: "Read active and recent sandbox process resource usage for a project",
      status: 200,
      response: "ProjectResources"
    },
    inspect_work_conflicts: %{
      summary:
        "Inspect potential merge conflicts for a work branch without modifying the working tree",
      status: 200,
      response: "ConflictReport"
    },
    resolve_work_conflicts: %{
      summary: "Resolve merge conflicts for a work branch or abort",
      status: 200,
      response: "ConflictResolution",
      request: "ResolveConflictsRequest"
    },
    merge_works_batch: %{
      summary: "Sequentially merge multiple work branches into the workspace",
      status: 200,
      response: "MergeBatchResult",
      request: "MergeBatchRequest"
    },
    start_device_auth: %{
      summary: "Start an OAuth 2.0 Device Authorization flow for a configured provider",
      status: 200,
      response: "DeviceAuth"
    },
    list_nodes: %{
      summary: "List configured peer nodes with credentials redacted",
      status: 200,
      response: "Nodes"
    },
    register_node: %{
      summary: "Register or update a node in the server registry, on a local socket",
      status: 201,
      response: "Node",
      request: "RegisterNode"
    },
    delete_node: %{
      summary: "Remove a node from the server registry, on a local socket",
      status: 200,
      response: "DeletedNode"
    },
    get_analytics: %{
      summary: "Aggregate cross-project usage, activity, and resource analytics",
      status: 200,
      response: "Analytics",
      days: true,
      project_filter: true
    }
  }

  defmacro route(method, path, operation, do: body) do
    unless method in [:get, :post, :put, :delete] and is_binary(path) and
             Map.has_key?(@operations, operation) do
      raise ArgumentError, "invalid OpenAPI route #{inspect({method, path, operation})}"
    end

    quote do
      @openapi_routes {unquote(method), unquote(path), unquote(operation)}

      Plug.Router.match unquote(path), via: unquote(method) do
        unquote(body)
      end
    end
  end

  defmacro __before_compile__(env) do
    routes = env.module |> Module.get_attribute(:openapi_routes) |> Enum.reverse()

    quote do
      def openapi_routes, do: unquote(Macro.escape(routes))
    end
  end

  @spec document([{atom, String.t(), atom}]) :: map
  def document(routes) do
    paths =
      Enum.reduce(routes, %{}, fn {method, path, id}, acc ->
        path = String.replace(path, ~r/:([a-z_]+)/, "{\\1}")

        Map.update(
          acc,
          path,
          %{method => operation(id, path)},
          &Map.put(&1, method, operation(id, path))
        )
      end)

    %{
      openapi: "3.1.0",
      info: %{title: "Omunculus HTTP API", version: "1.0.0"},
      paths: paths,
      security: [%{bearerAuth: []}],
      components: %{
        securitySchemes: %{bearerAuth: %{type: "http", scheme: "bearer", bearerFormat: "JWT"}},
        schemas: schemas()
      }
    }
  end

  defp operation(id, path) do
    spec = Map.fetch!(@operations, id)

    %{
      operationId: Atom.to_string(id),
      summary: spec.summary,
      parameters: parameters(path, spec),
      responses: responses(spec)
    }
    |> Maps.maybe_put(:requestBody, spec[:request] && request(spec.request))
    |> Maps.maybe_put(:security, if(spec[:public], do: [], else: nil))
  end

  defp parameters(path, spec) do
    path_params =
      Regex.scan(~r/\{([a-z_]+)\}/, path, capture: :all_but_first)
      |> Enum.map(fn [name] ->
        schema =
          if name == "kind",
            do: %{type: "string", enum: ~w(works runs prompts requests inbox)},
            else: %{type: "string"}

        %{name: name, in: "path", required: true, schema: schema}
      end)

    path_params
    |> maybe_append(
      spec[:cursor] &&
        %{
          name: "after",
          in: "query",
          schema: %{type: "string"},
          description: "Opaque event cursor"
        }
    )
    |> maybe_append(
      spec[:whole] &&
        %{name: "whole", in: "query", schema: %{type: "boolean"}, description: "The whole setup"}
    )
    |> maybe_append(
      spec[:conversation] &&
        %{
          name: "conversation",
          in: "query",
          schema: %{type: "string"},
          description: "Only this conversation's replies"
        }
    )
    |> maybe_append(
      spec[:revision] &&
        %{
          name: "revision",
          in: "query",
          required: true,
          schema: %{type: "string"},
          description: "The revision the item was read at"
        }
    )
    |> maybe_append(
      spec[:states] &&
        %{
          name: "state",
          in: "query",
          schema: %{type: "string", enum: Omunculus.Server.Contract.work_states()},
          description: "Only the works in this state"
        }
    )
    |> maybe_append(
      spec[:limit] &&
        %{
          name: "limit",
          in: "query",
          schema: %{type: "integer", minimum: 1},
          description: "Only the newest events"
        }
    )
    |> maybe_append(
      spec[:days] &&
        %{
          name: "days",
          in: "query",
          schema: %{type: "integer", minimum: 1},
          description: "Limit analytics window to the last N days (e.g. 7, 30, 90)"
        }
    )
    |> maybe_append(
      spec[:project_filter] &&
        %{
          name: "project_id",
          in: "query",
          schema: %{type: "string"},
          description: "Restrict analytics to a single readable project"
        }
    )
    |> maybe_append(
      spec[:idempotent] &&
        %{
          name: "Idempotency-Key",
          in: "header",
          required: true,
          schema: %{type: "string", minLength: 1, maxLength: 128}
        }
    )
  end

  defp responses(spec) do
    success =
      case spec.response do
        :health ->
          %{
            description: "Server is running",
            content: %{"text/plain" => %{schema: %{type: "string"}}}
          }

        :openapi ->
          %{description: "OpenAPI document", content: json(%{type: "object"})}

        :file ->
          %{
            description: "The file, of the media type it was kept with",
            content: %{
              "application/octet-stream" => %{schema: %{type: "string", format: "binary"}}
            }
          }

        :stream ->
          %{
            description:
              "Switches to a WebSocket that sends each later event and partial model reply as a JSON text frame"
          }

        name ->
          %{description: spec.summary, content: json(ref(name))}
      end

    if spec[:public] do
      %{spec.status => success}
    else
      Map.put(common_errors(), spec.status, success)
    end
  end

  defp common_errors do
    for {status, description} <- [
          {400, "Invalid request"},
          {401, "Missing or invalid bearer token"},
          {403, "Forbidden"},
          {404, "Resource unavailable"},
          {409, "Command conflict"},
          {422, "Tool refused the command"},
          {500, "Internal server error"}
        ],
        into: %{} do
      {status, %{description: description, content: json(ref("Error"))}}
    end
  end

  defp request(name), do: %{required: true, content: json(ref(name))}
  defp json(schema), do: %{"application/json" => %{schema: schema}}
  defp ref(name), do: %{"$ref" => "#/components/schemas/#{name}"}
  defp maybe_append(list, nil), do: list
  defp maybe_append(list, value), do: list ++ [value]

  defp object(properties, required \\ []),
    do: %{type: "object", properties: properties, required: required}

  defp string, do: %{type: "string"}
  defp nullable_string, do: %{type: ["string", "null"]}
  defp array(schema), do: %{type: "array", items: schema}

  defp schemas do
    %{
      "Principal" => object(%{issuer: string(), subject: string()}, ~w(issuer subject)),
      "Conversation" =>
        object(
          %{
            id: string(),
            created_at: string(),
            created_issuer: string(),
            created_subject: string(),
            job: nullable_string()
          },
          ~w(id created_at created_issuer created_subject job)
        ),
      "CreatedConversation" => object(%{id: string(), cursor: string()}, ~w(id cursor)),
      "CreateConversation" => object(%{}),
      "Conversations" => object(%{items: array(ref("Conversation"))}, ["items"]),
      "ReadMark" =>
        object(
          %{
            conversation_id: string(),
            issuer: string(),
            subject: string(),
            read_sequence: %{type: "integer", minimum: 0},
            read_event_id: nullable_string(),
            updated_at: string()
          },
          ~w(conversation_id issuer subject read_sequence read_event_id updated_at)
        ),
      "ReadMarks" => object(%{items: array(ref("ReadMark"))}, ["items"]),
      "PutReadMark" =>
        object(
          %{
            read_sequence: %{type: "integer", minimum: 0},
            read_event_id: nullable_string()
          },
          ["read_sequence"]
        ),
      "Projects" =>
        object(%{items: array(object(%{id: string(), socket: string()}, ["id"]))}, ["items"]),
      "Capabilities" => object(%{items: array(string())}, ["items"]),
      "Accepted" =>
        object(
          %{status: %{type: "string", const: "accepted"}, cursor: %{type: ["string", "null"]}},
          ["status", "cursor"]
        ),
      "Error" => object(%{error: string(), message: string()}, ["error"]),
      "LocalCommand" => object(%{name: string(), args: %{type: "object"}}, ["name"]),
      "RegisterProject" => object(%{id: string(), config: string()}, ~w(id config)),
      "RegisteredProject" => object(%{id: string()}, ["id"]),
      "ProjectPreset" => object(%{name: string(), description: string()}, ~w(name description)),
      "ProjectPresets" => object(%{items: array(ref("ProjectPreset"))}, ["items"]),
      "GitHubRepo" =>
        object(
          %{
            full_name: string(),
            name: string(),
            url: string(),
            ssh_url: string(),
            private: %{type: "boolean"},
            description: string(),
            updated_at: string()
          },
          ~w(full_name name url ssh_url private description updated_at)
        ),
      "GitHubRepos" =>
        object(
          %{
            available: %{type: "boolean"},
            reason: nullable_string(),
            message: nullable_string(),
            items: array(ref("GitHubRepo"))
          },
          ~w(available items)
        ),
      "CreateProject" =>
        object(%{
          id: string(),
          path: string(),
          parent_dir: string(),
          preset: string(),
          git_init: %{type: "boolean"},
          git_remote: string(),
          clone_url: string(),
          reuse_existing: %{type: "boolean"},
          owner: %{anyOf: [string(), ref("Principal")]}
        }),
      "CreatedProject" =>
        object(
          %{
            id: string(),
            path: string(),
            config_path: string(),
            preset: string(),
            reused_config: %{type: "boolean"},
            cloned: %{type: "boolean"},
            registered: %{type: "boolean"},
            live: %{type: "boolean"}
          },
          ~w(id path config_path preset reused_config cloned registered live)
        ),
      "RegisterNode" =>
        object(
          %{
            id: string(),
            url: string(),
            socket: string(),
            token_env: string(),
            token: string()
          },
          ["id"]
        ),
      "DeletedNode" => object(%{id: string(), deleted: %{type: "boolean"}}, ~w(id deleted)),
      "CommandOutput" => object(%{output: string()}, ["output"]),
      "Bootstrapped" => object(%{status: %{type: "string", const: "bootstrapped"}}, ["status"]),
      "Updated" => object(%{status: %{type: "string", const: "updated"}}, ["status"]),
      "Removed" => object(%{status: %{type: "string", const: "removed"}}, ["status"]),
      "Membership" =>
        object(%{issuer: string(), subject: string(), role: string()}, ~w(issuer subject role)),
      "Member" =>
        object(
          %{issuer: string(), subject: string(), role: string(), updated_at: string()},
          ~w(issuer subject role updated_at)
        ),
      "Members" => object(%{items: array(ref("Member"))}, ["items"]),
      "UsageTotals" =>
        object(
          %{
            replies: %{type: "integer"},
            input: %{type: "number"},
            fresh: %{type: "number"},
            cache_write: %{type: "number"},
            cached: %{type: "number"},
            output: %{type: "number"},
            cost: %{type: "number"}
          },
          ~w(replies input fresh cache_write cached output cost)
        ),
      "UsageEntry" => %{
        allOf: [
          ref("UsageTotals"),
          object(
            %{
              usd: %{type: ["number", "null"]},
              models: array(string()),
              unpriced: array(string())
            },
            ~w(usd models unpriced)
          )
        ]
      },
      "Usage" =>
        object(
          %{
            agents:
              array(%{
                allOf: [ref("UsageEntry"), object(%{agent: string()}, ["agent"])]
              }),
            works:
              array(
                object(
                  %{
                    work: string(),
                    own: ref("UsageEntry"),
                    branch: ref("UsageEntry"),
                    calls:
                      array(
                        object(
                          %{
                            model: nullable_string(),
                            provider: nullable_string(),
                            usd: %{type: ["number", "null"]},
                            fresh: %{type: "number"},
                            cache_write: %{type: "number"},
                            cached: %{type: "number"},
                            output: %{type: "number"}
                          },
                          ~w(model provider usd fresh cache_write cached output)
                        )
                      )
                  },
                  ~w(work own branch calls)
                )
              ),
            total: %{
              allOf: [
                ref("UsageEntry"),
                object(%{usd: %{type: "number"}}, ["usd"])
              ]
            }
          },
          ~w(agents works total)
        ),
      "ConfigView" =>
        object(%{revision: string()}, ["revision"]) |> Map.put(:additionalProperties, true),
      "ConfigWrite" =>
        object(
          %{revision: string(), value: %{type: "object"}, from: string()},
          ~w(revision value)
        ),
      "SendMessage" => %{
        oneOf: [
          object(
            %{
              message: string(),
              subject: string(),
              agent: string(),
              attachments: array(ref("Attachment"))
            },
            ~w(message agent)
          ),
          object(
            %{
              message: string(),
              subject: string(),
              work_id: string(),
              attachments: array(ref("Attachment"))
            },
            ~w(message work_id)
          )
        ]
      },
      "Attachment" =>
        object(
          %{
            name: string(),
            media_type: string(),
            data: %{type: "string", contentEncoding: "base64"}
          },
          ~w(name media_type data)
        ),
      "CreateRequest" =>
        object(%{question: string(), options: array(string()), to: string()}, ~w(question)),
      "EscalateRequests" =>
        object(
          %{
            reason: string(),
            origins: %{type: "object", minProperties: 1, additionalProperties: string()},
            to: string()
          },
          ~w(reason origins)
        ),
      "ReplyRequest" =>
        object(
          %{
            option: string(),
            body: string(),
            attachments: array(ref("Attachment")),
            parts: %{type: "object", additionalProperties: ref("ReplyRequest")}
          },
          ~w(body)
        ),
      "ProvideSecretRequest" => %{
        oneOf: [
          object(%{value: string()}, ["value"]),
          object(%{omapass_account: string()}, ["omapass_account"])
        ]
      },
      "ProvideSecretResponse" =>
        object(
          %{
            ok: %{type: "boolean", const: true},
            request_id: string(),
            secret_name: string(),
            one_shot: %{type: "boolean"}
          },
          ~w(ok request_id secret_name one_shot)
        ),
      "Comment" =>
        object(%{body: string(), work_id: string(), request_id: string(), inbox_id: string()}, [
          "body"
        ]),
      "Work" =>
        object(
          %{
            id: string(),
            conversation_id: nullable_string(),
            parent_id: nullable_string(),
            workspace: nullable_string(),
            assignee: nullable_string(),
            title: string(),
            goal: string(),
            workflow: nullable_string(),
            stage: nullable_string(),
            state: %{type: "string", enum: Omunculus.Server.Contract.work_states()},
            waiting: nullable_string(),
            created_at: string(),
            updated_at: nullable_string()
          },
          ["id", "title", "goal", "state"]
        ),
      "Works" => object(%{items: array(ref("Work"))}, ["items"]),
      "Runs" => object(%{items: array(ref("Run"))}, ["items"]),
      "Requests" => object(%{items: array(ref("Request"))}, ["items"]),
      "Run" =>
        object(
          %{
            id: string(),
            work_id: nullable_string(),
            agent: string(),
            depth: string(),
            via: nullable_string(),
            request_id: nullable_string(),
            status: string(),
            started_at: nullable_string(),
            finished_at: nullable_string(),
            origin_issuer: nullable_string(),
            origin_subject: nullable_string()
          },
          ["id", "status"]
        ),
      "Prompt" =>
        object(
          %{
            id: string(),
            kind: string(),
            body: string(),
            subject: nullable_string(),
            run_id: nullable_string(),
            created_at: string(),
            actor_issuer: nullable_string(),
            actor_subject: nullable_string()
          },
          ["id", "kind", "body"]
        ),
      "Request" =>
        object(
          %{
            id: string(),
            run_id: nullable_string(),
            requester: %{type: "object"},
            work_id: nullable_string(),
            options: %{type: "object"},
            origins: %{type: "object", additionalProperties: ref("Request")},
            reason: nullable_string(),
            workflow: nullable_string(),
            stage: nullable_string(),
            arbiter: %{type: "object"},
            interception: %{
              oneOf: [
                object(
                  %{
                    action: %{type: "string", enum: ~w(ask comment attach grant tool)},
                    summary: string(),
                    target: nullable_string(),
                    args: %{
                      type: "array",
                      items: object(%{name: string(), value: string()}, ~w(name value))
                    },
                    files: %{
                      type: "array",
                      items: object(%{name: string(), bytes: %{type: "integer"}}, ~w(name bytes))
                    },
                    level: %{type: "integer"},
                    under: %{
                      oneOf: [
                        object(
                          %{agent: nullable_string(), title: nullable_string()},
                          ~w(agent title)
                        ),
                        %{type: "null"}
                      ]
                    },
                    step: %{type: "integer"},
                    of: %{type: "integer"}
                  },
                  ~w(action summary target args files level under step of)
                ),
                %{type: "null"}
              ]
            },
            status: %{type: "string", enum: ~w(pending escalated closed)},
            created_at: string()
          },
          ["id", "options", "status"]
        ),
      "Inbox" =>
        object(
          %{
            id: string(),
            run_id: string(),
            agent: string(),
            work_id: nullable_string(),
            read_at: nullable_string(),
            created_at: string()
          },
          ["id"]
        ),
      "Items" =>
        object(%{items: array(%{oneOf: Enum.map(~w(Work Run Prompt Request Inbox), &ref/1)})}, [
          "items"
        ]),
      "Snapshot" =>
        object(
          %{
            v: %{type: "integer"},
            conversation: ref("Conversation"),
            cursor: string(),
            works: array(ref("Work")),
            runs: array(ref("Run")),
            prompts: array(ref("Prompt")),
            requests: array(ref("Request")),
            inbox: array(ref("Inbox"))
          },
          ~w(v conversation cursor works runs prompts requests inbox)
        ),
      "Event" =>
        object(
          %{
            v: %{type: "integer"},
            cursor: string(),
            project: string(),
            conversation_id: nullable_string(),
            type: string(),
            at: string(),
            actor: %{
              anyOf: [
                object(
                  %{kind: %{const: "human"}, issuer: string(), subject: string()},
                  ~w(kind issuer subject)
                ),
                object(%{kind: %{const: "agent"}, id: string()}, ~w(kind id)),
                object(%{kind: %{const: "harness"}}, ["kind"]),
                %{type: "null"}
              ]
            },
            origin: %{oneOf: [ref("Principal"), %{type: "null"}]},
            run_id: nullable_string(),
            work_id: nullable_string(),
            request_id: nullable_string(),
            released_by: nullable_string(),
            inbox_id: nullable_string(),
            prompt_id: nullable_string(),
            comment_id: nullable_string(),
            body: %{}
          },
          ~w(v cursor project type at)
        ),
      "Events" => object(%{events: array(ref("Event"))}, ["events"]),
      "Job" =>
        object(
          %{
            id: string(),
            name: string(),
            state: %{type: "string", enum: Omunculus.Jobs.states()},
            version: %{type: "integer"},
            agent: nullable_string(),
            workflow: nullable_string(),
            tool: nullable_string(),
            args: %{type: ["object", "null"]},
            message: nullable_string(),
            schedule: string(),
            timezone: string(),
            conversation_id: nullable_string(),
            workspace: nullable_string(),
            condition: nullable_string(),
            condition_args: %{type: ["object", "null"]},
            end_at: nullable_string(),
            owner: %{type: "object"},
            delivery: nullable_string(),
            read_at: nullable_string(),
            origin: %{type: "object"},
            state_reason: nullable_string(),
            created_at: string(),
            updated_at: string(),
            fires: %{type: "object"},
            last_fire: %{type: ["object", "null"]},
            next_fire: nullable_string()
          },
          ~w(id name state version schedule timezone owner)
        ),
      "Jobs" => object(%{items: array(ref("Job"))}, ["items"]),
      "JobMessage" =>
        object(
          %{
            id: string(),
            job_id: string(),
            sender: object(%{kind: %{const: "job"}, name: string()}, ~w(kind name)),
            at: string(),
            text: string(),
            conversation_id: nullable_string(),
            run_ids: array(string()),
            unread: %{type: "boolean"}
          },
          ~w(id job_id sender at text unread)
        ),
      "JobPreviewRequest" =>
        object(
          %{
            schedule: string(),
            timezone: string(),
            target: object(%{agent: string(), workflow: string()})
          },
          ~w(schedule timezone target)
        ),
      "JobPreview" =>
        object(
          %{
            next: array(string()),
            estimate_usd: %{type: ["number", "null"]},
            basis: string()
          },
          ~w(next estimate_usd basis)
        ),
      "JobMessages" => object(%{items: array(ref("JobMessage"))}, ["items"]),
      "JobEvents" => object(%{events: array(%{type: "object"})}, ["events"]),
      "JobWrite" =>
        object(%{
          name: string(),
          as: string(),
          state: %{type: "string", enum: ["proposed", "active"]},
          reason: string(),
          channel: %{type: "string", enum: ["api", "console"]},
          agent: string(),
          workflow: string(),
          tool: string(),
          args: %{type: "object"},
          message: string(),
          schedule: string(),
          timezone: string(),
          conversation_id: string(),
          workspace: string(),
          condition: string(),
          condition_args: %{type: "object"},
          end_at: string(),
          owner: string(),
          delivery: %{type: "string", enum: ["owner_inbox"]}
        }),
      "Artifacts" => object(%{items: array(ref("Artifact"))}, ["items"]),
      "Artifact" =>
        object(
          %{
            name: string(),
            kind: string(),
            retention: %{type: "string", enum: Omunculus.Artifacts.retentions()},
            conversation_id: string(),
            versions: array(ref("ArtifactVersion"))
          },
          ~w(name kind retention versions)
        ),
      "ArtifactVersion" =>
        object(
          %{
            conversation_id: string(),
            version: %{type: "integer"},
            media_type: string(),
            bytes: %{type: "integer"},
            sha256: string(),
            note: string(),
            retention: %{type: "string", enum: Omunculus.Artifacts.retentions()},
            at: string(),
            by: string(),
            work_id: nullable_string()
          },
          ~w(version media_type bytes sha256 retention at by work_id)
        ),
      "StoppedRun" =>
        object(
          %{stopped: %{type: "boolean", const: true}, run_id: string()},
          ~w(stopped run_id)
        ),
      "ResourceRun" =>
        object(
          %{
            run_id: nullable_string(),
            work_id: nullable_string(),
            os_pid: %{type: "integer"},
            status: %{type: "string", enum: ~w(active completed)},
            rss_bytes: %{type: "integer"},
            peak_rss_bytes: %{type: "integer"},
            cpu_ms: %{type: "integer"},
            pids: array(%{type: "integer"}),
            started_at: %{type: "integer"},
            finished_at: %{type: ["integer", "null"]}
          },
          ~w(os_pid status rss_bytes peak_rss_bytes cpu_ms pids started_at)
        ),
      "ProjectResources" =>
        object(
          %{
            active_processes: %{type: "integer"},
            rss_bytes: %{type: "integer"},
            peak_rss_bytes: %{type: "integer"},
            cpu_ms: %{type: "integer"},
            runs: array(ref("ResourceRun"))
          },
          ~w(active_processes rss_bytes peak_rss_bytes cpu_ms runs)
        ),
      "ConflictHunk" =>
        object(
          %{
            index: %{type: "integer"},
            current: string(),
            incoming: string(),
            raw: string()
          },
          ~w(index current incoming raw)
        ),
      "ConflictFile" =>
        object(
          %{
            path: string(),
            hunks: array(ref("ConflictHunk"))
          },
          ~w(path hunks)
        ),
      "ConflictReport" =>
        object(
          %{
            work_id: string(),
            branch: string(),
            base: string(),
            conflicted: %{type: "boolean"},
            files: array(ref("ConflictFile"))
          },
          ~w(work_id branch base conflicted files)
        ),
      "ResolveConflictsRequest" => %{
        oneOf: [
          object(
            %{
              resolutions: %{
                oneOf: [
                  %{type: "string", const: "abort"},
                  %{
                    type: "object",
                    additionalProperties: %{
                      oneOf: [
                        %{type: "string", enum: ~w(current incoming both abort)},
                        object(
                          %{
                            strategy: %{
                              type: "string",
                              enum: ~w(current incoming both custom abort)
                            },
                            content: string()
                          },
                          ["strategy"]
                        )
                      ]
                    }
                  }
                ]
              },
              message: string()
            },
            ["resolutions"]
          ),
          object(%{abort: %{type: "boolean", const: true}}, ["abort"])
        ]
      },
      "ConflictResolution" =>
        object(
          %{
            work_id: string(),
            commit: nullable_string(),
            resolved_files: array(string()),
            aborted: %{type: "boolean"}
          },
          ~w(work_id commit resolved_files aborted)
        ),
      "MergeBatchRequest" =>
        object(
          %{
            work_ids: array(string()),
            stop_on_conflict: %{type: "boolean"},
            atomic: %{type: "boolean"}
          },
          ["work_ids"]
        ),
      "MergeBatchConflict" =>
        object(
          %{work_id: string(), paths: array(string())},
          ~w(work_id paths)
        ),
      "MergeBatchError" =>
        object(
          %{work_id: string(), reason: string()},
          ~w(work_id reason)
        ),
      "MergeBatchResult" =>
        object(
          %{
            merged: array(string()),
            conflicts: array(ref("MergeBatchConflict")),
            errors: array(ref("MergeBatchError"))
          },
          ~w(merged conflicts errors)
        ),
      "DeviceAuth" =>
        object(
          %{
            provider: string(),
            user_code: string(),
            verification_uri: string(),
            verification_uri_complete: nullable_string(),
            interval: %{type: "integer"},
            expires_in: %{type: "integer"}
          },
          ~w(provider user_code verification_uri verification_uri_complete interval expires_in)
        ),
      "Node" =>
        object(
          %{
            id: string(),
            kind: %{type: "string", enum: ~w(http socket)},
            url: nullable_string(),
            socket: nullable_string(),
            auth_configured: %{type: "boolean"}
          },
          ~w(id kind url socket auth_configured)
        ),
      "Nodes" => object(%{items: array(ref("Node"))}, ["items"]),
      "AnalyticsTotals" =>
        object(
          %{
            spend_usd: %{type: "number"},
            input_tokens: %{type: "integer"},
            output_tokens: %{type: "integer"},
            cache_read_tokens: %{type: "integer"},
            runs: %{type: "integer"},
            works: %{type: "integer"},
            done_works: %{type: "integer"},
            artifacts: %{type: "integer"},
            saved_artifacts: %{type: "integer"},
            temp_artifacts: %{type: "integer"},
            commits: %{type: "integer"},
            lines_added: %{type: "integer"},
            lines_removed: %{type: "integer"}
          },
          ~w(spend_usd input_tokens output_tokens cache_read_tokens runs works done_works artifacts saved_artifacts temp_artifacts commits lines_added lines_removed)
        ),
      "AnalyticsAgent" =>
        object(
          %{
            agent: string(),
            project_id: string(),
            model: nullable_string(),
            runs: %{type: "integer"},
            works: %{type: "integer"},
            spend_usd: %{type: "number"},
            tokens: %{type: "integer"}
          },
          ~w(agent project_id model runs works spend_usd tokens)
        ),
      "AnalyticsProject" =>
        object(
          %{
            project_id: string(),
            runs: %{type: "integer"},
            works: %{type: "integer"},
            spend_usd: %{type: "number"},
            artifacts: %{type: "integer"},
            rss_bytes: %{type: "integer"},
            peak_rss_bytes: %{type: "integer"},
            cpu_ms: %{type: "integer"}
          },
          ~w(project_id runs works spend_usd artifacts rss_bytes peak_rss_bytes cpu_ms)
        ),
      "AnalyticsModel" =>
        object(
          %{
            model: string(),
            provider: nullable_string(),
            calls: %{type: "integer"},
            tokens: %{type: "integer"},
            cache_hit_pct: %{type: "number"},
            spend_usd: %{type: "number"}
          },
          ~w(model provider calls tokens cache_hit_pct spend_usd)
        ),
      "AnalyticsDaily" =>
        object(
          %{
            date: string(),
            runs: %{type: "integer"},
            works: %{type: "integer"},
            spend_usd: %{type: "number"}
          },
          ~w(date runs works spend_usd)
        ),
      "AnalyticsResource" =>
        object(
          %{
            project_id: string(),
            active_processes: %{type: "integer"},
            rss_bytes: %{type: "integer"},
            peak_rss_bytes: %{type: "integer"},
            cpu_ms: %{type: "integer"}
          },
          ~w(project_id active_processes rss_bytes peak_rss_bytes cpu_ms)
        ),
      "Analytics" =>
        object(
          %{
            totals: ref("AnalyticsTotals"),
            top_agents: array(ref("AnalyticsAgent")),
            top_projects: array(ref("AnalyticsProject")),
            top_models: array(ref("AnalyticsModel")),
            daily: array(ref("AnalyticsDaily")),
            resources: array(ref("AnalyticsResource"))
          },
          ~w(totals top_agents top_projects top_models daily resources)
        )
    }
  end
end
