defmodule Omunculus.Server.OpenAPITest do
  use ExUnit.Case, async: true

  alias Omunculus.Server.{OpenAPI, Router}

  test "the generated document has valid path parameters and local schema references" do
    document = Router.openapi_routes() |> OpenAPI.document() |> Jason.encode!() |> Jason.decode!()
    schemas = document["components"]["schemas"]

    assert length(Router.openapi_routes()) ==
             Enum.reduce(document["paths"], 0, fn {_path, methods}, count ->
               count + map_size(methods)
             end)

    for {path, methods} <- document["paths"], {_method, operation} <- methods do
      path_names =
        Regex.scan(~r/\{([a-z_]+)\}/, path, capture: :all_but_first)
        |> Enum.map(&hd/1)
        |> Enum.sort()

      parameter_names =
        operation["parameters"]
        |> Enum.filter(&(&1["in"] == "path" and &1["required"]))
        |> Enum.map(& &1["name"])
        |> Enum.sort()

      assert parameter_names == path_names
      assert map_size(operation["responses"]) > 0
    end

    for name <- local_references(document) do
      assert Map.has_key?(schemas, name)
    end
  end

  test "a work gives the workflow it goes through beside its stage" do
    schemas = Router.openapi_routes() |> OpenAPI.document() |> Jason.encode!() |> Jason.decode!()

    assert %{"workflow" => _, "stage" => _} =
             schemas["components"]["schemas"]["Work"]["properties"]

    assert %{workflow: "page", stage: "build"} =
             Omunculus.Server.Contract.item(:works, %{
               id: "w",
               conversation_id: "c",
               parent_id: nil,
               workspace: nil,
               assignee: "surgeon",
               title: "t",
               goal: "g",
               workflow: "page",
               stage: "build",
               state: "open",
               waiting: nil,
               created_at: "now",
               updated_at: nil
             })
  end

  test "an event of the harness has the harness as its actor, with no id" do
    schemas = Router.openapi_routes() |> OpenAPI.document() |> Jason.encode!() |> Jason.decode!()
    kinds = schemas["components"]["schemas"]["Event"]["properties"]["actor"]["anyOf"]
    assert %{"properties" => %{"kind" => %{"const" => "harness"}}} = Enum.at(kinds, 2)

    event = %{
      sequence: 1,
      conversation_id: "c",
      type: "break",
      at: "now",
      actor_kind: "harness",
      actor_id: nil,
      run_id: "r",
      work_id: "w",
      request_id: nil,
      released_by: nil,
      inbox_id: nil,
      prompt_id: nil,
      comment_id: nil,
      body: "{}"
    }

    assert %{actor: %{kind: "harness"} = actor} = Omunculus.Server.Contract.event("p", event)
    assert actor == %{kind: "harness"}
  end

  test "a project lists its works by state and streams its conversations' events" do
    document = Router.openapi_routes() |> OpenAPI.document() |> Jason.encode!() |> Jason.decode!()
    works = document["paths"]["/v1/projects/{project_id}/works"]["get"]
    assert works["responses"]["200"]["content"]["application/json"]["schema"]["$ref"] =~ "Works"
    state = Enum.find(works["parameters"], &(&1["name"] == "state"))
    assert state["in"] == "query"
    assert state["schema"]["enum"] == ~w(open waiting done cancelled)
    stream = document["paths"]["/v1/projects/{project_id}/stream"]["get"]
    assert Enum.any?(stream["parameters"], &(&1["name"] == "after"))
    schemas = document["components"]["schemas"]
    assert schemas["Work"]["properties"]["conversation_id"]
    assert schemas["Event"]["properties"]["conversation_id"]
  end

  test "reply requires text and offers an optional option" do
    document = Router.openapi_routes() |> OpenAPI.document() |> Jason.encode!() |> Jason.decode!()
    schema = document["components"]["schemas"]["ReplyRequest"]
    assert schema["required"] == ["body"]
    assert schema["properties"]["option"]["type"] == "string"
  end

  test "named replies recurse through neutral participants with human creation and escalation commands" do
    document = Router.openapi_routes() |> OpenAPI.document() |> Jason.encode!() |> Jason.decode!()
    schemas = document["components"]["schemas"]

    assert schemas["ReplyRequest"]["properties"]["parts"]["additionalProperties"]["$ref"] ==
             "#/components/schemas/ReplyRequest"

    assert schemas["Request"]["properties"]["status"]["enum"] == ~w(pending escalated closed)
    assert schemas["Request"]["properties"]["requester"]
    refute schemas["Request"]["properties"]["agent"]
    assert Enum.any?(Map.keys(document["paths"]), &String.ends_with?(&1, "/requests/escalate"))
    assert schemas["CreateRequest"]["required"] == ["question"]
    assert schemas["EscalateRequests"]["required"] == ~w(reason origins)
  end

  test "the config, the members and the usage of a project are documented" do
    document = Router.openapi_routes() |> OpenAPI.document() |> Jason.encode!() |> Jason.decode!()
    paths = document["paths"]
    config = "/v1/projects/{project_id}/config"

    assert paths[config]["get"]["operationId"] == "get_config"
    assert Enum.any?(paths[config]["get"]["parameters"], &(&1["name"] == "whole"))
    assert paths[config <> "/{section}"]["get"]["operationId"] == "get_config_section"
    assert paths[config <> "/{section}"]["put"]["requestBody"]
    assert paths[config <> "/{section}"]["delete"]["operationId"] == "delete_config_table"

    item = paths[config <> "/{section}/{name}"]
    assert Map.keys(item) |> Enum.sort() == ~w(delete get put)

    assert item["put"]["requestBody"]["content"]["application/json"]["schema"]["$ref"] =~
             "ConfigWrite"

    revision = Enum.find(item["delete"]["parameters"], &(&1["name"] == "revision"))
    assert revision["in"] == "query" and revision["required"]

    assert document["components"]["schemas"]["ConfigWrite"]["required"] == ~w(revision value)

    assert paths["/v1/projects/{project_id}/members"]["get"]["operationId"] ==
             "list_project_members"

    assert paths["/v1/projects/{project_id}/members"]["post"]
    assert paths["/v1/projects/{project_id}/usage"]["get"]["operationId"] == "get_usage"
    assert document["components"]["schemas"]["Usage"]["required"] == ~w(agents works total)
  end

  test "read marks and project aggregates are documented" do
    document = Router.openapi_routes() |> OpenAPI.document() |> Jason.encode!() |> Jason.decode!()
    paths = document["paths"]
    schemas = document["components"]["schemas"]

    assert paths["/v1/projects/{project_id}/read-marks"]["get"]["operationId"] ==
             "list_read_marks"

    read_mark = "/v1/projects/{project_id}/conversations/{conversation_id}/read-mark"
    assert paths[read_mark]["get"]["operationId"] == "get_read_mark"
    assert paths[read_mark]["put"]["operationId"] == "put_read_mark"
    assert paths[read_mark]["put"]["requestBody"]

    assert paths["/v1/projects/{project_id}/artifacts"]["get"]["operationId"] ==
             "list_project_artifacts"

    assert paths["/v1/projects/{project_id}/runs"]["get"]["operationId"] == "list_project_runs"

    assert paths["/v1/projects/{project_id}/requests"]["get"]["operationId"] ==
             "list_project_requests"

    assert schemas["ReadMark"]["required"] ==
             ~w(conversation_id issuer subject read_sequence read_event_id updated_at)

    assert schemas["PutReadMark"]["required"] == ["read_sequence"]
    assert schemas["Runs"]
    assert schemas["Requests"]
  end

  defp local_references(%{"$ref" => "#/components/schemas/" <> name} = map),
    do: [name | nested_references(Map.delete(map, "$ref"))]

  defp local_references(map) when is_map(map), do: nested_references(map)
  defp local_references(list) when is_list(list), do: Enum.flat_map(list, &local_references/1)
  defp local_references(_), do: []

  defp nested_references(map), do: map |> Map.values() |> Enum.flat_map(&local_references/1)
end
