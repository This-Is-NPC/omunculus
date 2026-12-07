defmodule Omunculus.Tools.WebSearch do
  @moduledoc """
  Builtin `web_search` tool: queries a configured web search endpoint (or
  DuckDuckGo by default) and returns formatted titles, URLs, and snippets.

  In a sandboxed run, requires `sandbox.network` (`policy.network == "host"`).
  Endpoint resolution order: `args["endpoint"]`, `[settings.web_search]
  endpoint`, application config `:web_search_endpoint`, `OMUNCULUS_SEARCH_URL`,
  and finally the DuckDuckGo Instant Answer API.
  """

  alias Omunculus.Execution.Policy
  alias Omunculus.Tools.Out

  @default_endpoint "https://api.duckduckgo.com/"
  @default_limit 5
  @min_limit 1
  @max_limit 10
  @default_timeout_ms 10_000

  @spec run(map(), Policy.t() | nil) :: map()
  def run(input, policy \\ nil)

  def run(%{args: args} = input, policy) when is_map(args) do
    view = Map.get(input, :view) || %{}

    with :ok <- check_network(policy),
         {:ok, query} <- parse_query(args),
         {:ok, limit} <- parse_limit(args),
         {:ok, endpoint} <- resolve_endpoint(args, view),
         timeout_ms = resolve_timeout(view, policy),
         {:ok, results} <- fetch(endpoint, query, limit, timeout_ms) do
      formatted = format_results(query, results, limit)
      Out.ok(Out.cut(formatted, max_output_bytes(policy)))
    else
      {:error, message} when is_binary(message) -> Out.fail(message)
      {:error, reason} -> Out.fail("search failed: #{inspect(reason)}")
    end
  end

  def run(_input, _policy), do: Out.fail("query required")

  # --- Policy & argument validation ---

  defp check_network(nil), do: :ok
  defp check_network(%Policy{network: "host"}), do: :ok
  defp check_network(%Policy{}), do: {:error, Out.closed_network()}

  defp parse_query(args) do
    case Map.get(args, "query") do
      value when is_binary(value) ->
        case String.trim(value) do
          "" -> {:error, "query required"}
          query -> {:ok, query}
        end

      _ ->
        {:error, "query required"}
    end
  end

  defp parse_limit(args) do
    case Map.get(args, "limit") do
      nil ->
        {:ok, @default_limit}

      n when is_integer(n) and n >= @min_limit and n <= @max_limit ->
        {:ok, n}

      text when is_binary(text) ->
        case Integer.parse(String.trim(text)) do
          {n, ""} when n >= @min_limit and n <= @max_limit -> {:ok, n}
          _ -> {:error, "limit must be an integer between #{@min_limit} and #{@max_limit}"}
        end

      _ ->
        {:error, "limit must be an integer between #{@min_limit} and #{@max_limit}"}
    end
  end

  defp resolve_endpoint(args, view) do
    case Map.fetch(args, "endpoint") do
      {:ok, nil} ->
        configured_endpoint(view)

      {:ok, value} when is_binary(value) ->
        validate_url(String.trim(value))

      {:ok, _invalid} ->
        {:error, "endpoint must be an http or https URL"}

      :error ->
        configured_endpoint(view)
    end
  end

  defp configured_endpoint(view) do
    candidate =
      non_empty_binary(view_setting(view, "endpoint")) ||
        non_empty_binary(Application.get_env(:omunculus, :web_search_endpoint)) ||
        non_empty_binary(System.get_env("OMUNCULUS_SEARCH_URL")) ||
        @default_endpoint

    validate_url(candidate)
  end

  defp validate_url(url) when is_binary(url) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        {:ok, url}

      _ ->
        {:error, "endpoint must be an http or https URL"}
    end
  end

  defp resolve_timeout(view, policy) do
    case view_setting(view, "timeout_ms") do
      ms when is_integer(ms) and ms > 0 ->
        ms

      _ ->
        case policy do
          %Policy{limits: %{timeout_ms: ms}} when is_integer(ms) and ms > 0 ->
            min(ms, @default_timeout_ms)

          _ ->
            @default_timeout_ms
        end
    end
  end

  defp max_output_bytes(%Policy{limits: %{max_output_bytes: limit}})
       when is_integer(limit) and limit > 0,
       do: limit

  defp max_output_bytes(_policy), do: nil

  defp view_setting(view, key) when is_map(view) do
    case Map.get(view, "web_search") do
      %{} = settings -> Map.get(settings, key)
      _ -> nil
    end
  end

  defp view_setting(_view, _key), do: nil

  defp non_empty_binary(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp non_empty_binary(_value), do: nil

  # --- HTTP request ---

  defp fetch(endpoint, query, limit, timeout_ms) do
    params = query_params(endpoint, query, limit)

    Req.get(endpoint,
      params: params,
      headers: [
        {"accept", "application/json, text/html;q=0.9"},
        {"user-agent", "omunculus/web_search"}
      ],
      receive_timeout: timeout_ms,
      connect_options: [timeout: min(timeout_ms, 5_000)],
      retry: false,
      decode_body: false
    )
    |> handle_response()
  rescue
    exception ->
      {:error, "search request failed: #{Exception.message(exception)}"}
  end

  defp query_params(endpoint, query, limit) do
    uri = URI.parse(endpoint)
    host = String.downcase(uri.host || "")
    path = String.downcase(uri.path || "")

    cond do
      String.contains?(host, "duckduckgo.com") and String.contains?(path, "/html") ->
        [{"q", query}]

      String.contains?(host, "duckduckgo.com") ->
        [
          {"q", query},
          {"format", "json"},
          {"no_html", "1"},
          {"skip_disambig", "1"}
        ]

      true ->
        [
          {"q", query},
          {"format", "json"},
          {"limit", Integer.to_string(limit)}
        ]
    end
  end

  defp handle_response({:ok, %Req.Response{status: 200, body: body} = response}) do
    content_type =
      response
      |> Req.Response.get_header("content-type")
      |> List.first("")
      |> String.downcase()

    parse_body(body, content_type)
  end

  defp handle_response({:ok, %Req.Response{status: status}}) do
    {:error, "search request failed with HTTP #{status}"}
  end

  defp handle_response({:error, %{reason: :timeout}}) do
    {:error, "search request timed out"}
  end

  defp handle_response({:error, %{__exception__: true} = exception}) do
    {:error, "search request failed: #{Exception.message(exception)}"}
  end

  defp handle_response({:error, reason}) do
    {:error, "search request failed: #{inspect(reason)}"}
  end

  # --- Response parsing ---

  defp parse_body(body, content_type) when is_binary(body) do
    trimmed = String.trim_leading(body)

    cond do
      json_content_type?(content_type) ->
        decode_json(body)

      String.starts_with?(trimmed, "{") or String.starts_with?(trimmed, "[") ->
        decode_json(body)

      true ->
        {:ok, parse_html(body)}
    end
  end

  defp parse_body(_body, _content_type), do: {:ok, []}

  defp json_content_type?(content_type) do
    String.contains?(content_type, "application/json") or
      String.contains?(content_type, "+json") or
      String.contains?(content_type, "javascript")
  end

  defp decode_json(body) do
    case Jason.decode(body) do
      {:ok, data} -> {:ok, extract_json_results(data)}
      {:error, _reason} -> {:error, "search endpoint returned invalid JSON"}
    end
  end

  defp extract_json_results(%{"results" => results}) when is_list(results),
    do: normalize_items(results)

  defp extract_json_results(%{"items" => items}) when is_list(items),
    do: normalize_items(items)

  defp extract_json_results(%{} = ddg) do
    abstract =
      case non_empty_binary(ddg["AbstractText"]) do
        nil ->
          []

        text ->
          [
            %{
              title: non_empty_binary(ddg["Heading"]) || "Summary",
              url: non_empty_binary(ddg["AbstractURL"]) || "",
              snippet: text
            }
          ]
      end

    direct = ddg |> Map.get("Results", []) |> extract_ddg_topics()
    related = ddg |> Map.get("RelatedTopics", []) |> extract_ddg_topics()

    dedupe(abstract ++ direct ++ related)
  end

  defp extract_json_results(list) when is_list(list), do: normalize_items(list)
  defp extract_json_results(_other), do: []

  defp normalize_items(items) do
    items
    |> Enum.flat_map(fn
      %{} = item ->
        title =
          non_empty_binary(item["title"]) ||
            non_empty_binary(item["name"]) ||
            ""

        url =
          non_empty_binary(item["url"]) ||
            non_empty_binary(item["link"]) ||
            non_empty_binary(item["href"]) ||
            ""

        snippet =
          non_empty_binary(item["snippet"]) ||
            non_empty_binary(item["content"]) ||
            non_empty_binary(item["description"]) ||
            ""

        if title == "" and url == "" and snippet == "" do
          []
        else
          [%{title: if(title == "", do: url, else: title), url: url, snippet: snippet}]
        end

      _ ->
        []
    end)
    |> dedupe()
  end

  defp extract_ddg_topics(topics) when is_list(topics) do
    Enum.flat_map(topics, fn
      %{"Topics" => nested} when is_list(nested) ->
        extract_ddg_topics(nested)

      %{"Text" => text, "FirstURL" => url} when is_binary(text) and is_binary(url) ->
        {title, snippet} = split_ddg_text(text)
        [%{title: title, url: String.trim(url), snippet: snippet}]

      _ ->
        []
    end)
  end

  defp extract_ddg_topics(_other), do: []

  defp split_ddg_text(text) do
    trimmed = String.trim(text)

    case String.split(trimmed, " - ", parts: 2) do
      [title, snippet] -> {String.trim(title), String.trim(snippet)}
      [single] -> {single, ""}
    end
  end

  defp parse_html(html) do
    links =
      Regex.scan(
        ~r/<a\b[^>]*class="[^"]*\bresult__a\b[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)<\/a>/is,
        html
      )

    snippets =
      Regex.scan(
        ~r/<(?:a|div|span)\b[^>]*class="[^"]*\bresult__snippet\b[^"]*"[^>]*>(.*?)<\/(?:a|div|span)>/is,
        html
      )
      |> Enum.map(fn [_, inner] -> clean_html(inner) end)

    links
    |> Enum.with_index()
    |> Enum.map(fn {[_, href, raw_title], index} ->
      %{
        title: clean_html(raw_title),
        url: decode_ddg_url(unescape_html(href)),
        snippet: Enum.at(snippets, index, "")
      }
    end)
    |> Enum.reject(&(&1.title == "" and &1.url == ""))
    |> dedupe()
  end

  defp decode_ddg_url(url) do
    uri = URI.parse(url)

    case uri.query && URI.decode_query(uri.query) do
      %{"uddg" => target} when is_binary(target) and target != "" -> target
      _ -> url
    end
  end

  defp clean_html(text) do
    text
    |> String.replace(~r/<[^>]+>/, "")
    |> unescape_html()
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp unescape_html(text) do
    text
    |> String.replace("&amp;", "&")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
    |> String.replace("&#x27;", "'")
    |> String.replace("&nbsp;", " ")
  end

  defp dedupe(results) do
    Enum.uniq_by(results, fn %{title: title, url: url} -> {title, url} end)
  end

  # --- Output formatting ---

  defp format_results(query, [], _limit), do: "No results found for: #{query}"

  defp format_results(_query, results, limit) do
    results
    |> Enum.take(limit)
    |> Enum.with_index(1)
    |> Enum.map_join("\n\n", fn {item, index} ->
      lines =
        ["#{index}. #{item.title}"] ++
          if(item.url != "", do: ["   #{item.url}"], else: []) ++
          if(item.snippet != "", do: ["   #{item.snippet}"], else: [])

      Enum.join(lines, "\n")
    end)
  end
end
