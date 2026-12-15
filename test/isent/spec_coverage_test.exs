defmodule Isent.SpecCoverageTest do
  # Fails when the OpenAPI document has something this SDK does not cover, so a contract change breaks CI until the
  # SDK follows it: an operation without a function, a request field (body, at any depth, or query) or enum value its
  # docs do not name, a response property the decoder does not know, an error name `Isent.Error` does not list, or a
  # field of a response holding a secret missing from its struct.
  use ExUnit.Case, async: true

  @spec_path Path.expand("../../openapi/isent.openapi.json", __DIR__)
  @external_resource @spec_path
  @document @spec_path |> File.read!() |> Jason.decode!()

  # Request fields the spec lists that the SDK refuses before sending, because the API rejects them.
  @not_accepted %{"emails.batch" => ~w(attachments filename content content_type content_id scheduled_at)}

  defp spec, do: @document

  # operationId => the doc of the function that calls it (its first doc names "(`operationId`)").
  defp operation_docs do
    {:ok, modules} = :application.get_key(:isent, :modules)

    for module <- modules,
        {:docs_v1, _, _, _, _, _, docs} <- [Code.fetch_docs(module)],
        {{:function, _name, _arity}, _, _, %{"en" => doc}, _} <- docs,
        [_, id] <- [Regex.run(~r/ \(`([A-Za-z.]+)`\)\n/, doc)],
        into: %{},
        do: {id, doc}
  end

  defp operations do
    for {path, item} <- spec()["paths"], {method, %{"operationId" => id} = operation} <- item do
      {id, path, method, operation}
    end
  end

  test "every operation has a function, and its docs name every request field and enum value" do
    docs = operation_docs()

    for {id, path, method, operation} <- operations() do
      doc = docs[id] || flunk("#{id}: no function documents (`#{id}`)")
      assert doc =~ "`#{String.upcase(method)} #{path}`", id

      query = for %{"in" => "query"} = parameter <- operation["parameters"] || [], do: parameter

      body =
        case get_in(operation, ["requestBody", "content", "application/json", "schema"]) do
          nil -> []
          schema -> [schema]
        end

      fields = Enum.map(query, & &1["name"]) ++ Enum.flat_map(body, &field_names/1)
      values = Enum.flat_map(query, &enum_values(&1["schema"])) ++ Enum.flat_map(body, &enum_values/1)

      for field <- Enum.uniq(fields) -- Map.get(@not_accepted, id, []) do
        assert doc =~ "`#{field}`", "#{id}: the docs do not name the field `#{field}`"
      end

      for value <- Enum.uniq(values) do
        assert doc =~ "`#{value}`", "#{id}: the docs do not name the value `#{value}`"
      end
    end
  end

  test "the decoder knows every property name in the spec" do
    missing = MapSet.difference(MapSet.new(property_names()), MapSet.new(Isent.Decoder.known_keys()))
    assert MapSet.size(missing) == 0, "not in Isent.Decoder's known keys: #{inspect(MapSet.to_list(missing))}"
  end

  test "Isent.Error lists every error name of the spec" do
    assert Enum.sort(Isent.Error.api_names()) ==
             Enum.sort(
               Enum.map(spec()["components"]["schemas"]["ApiError"]["properties"]["name"]["enum"], &String.to_atom/1)
             )
  end

  test "the structs of responses holding a secret have exactly the schema's fields" do
    for {schema, module} <- [{"ApiKeyCreated", Isent.ApiKeyCreated}, {"WebhookWithSecret", Isent.WebhookWithSecret}] do
      properties = spec()["components"]["schemas"][schema]["properties"] |> Map.keys() |> Enum.sort()
      assert properties == module.__fields__() |> Enum.map(&Atom.to_string/1) |> Enum.sort(), schema
    end
  end

  defp resolve(%{"$ref" => "#/components/schemas/" <> name}), do: resolve(spec()["components"]["schemas"][name])
  defp resolve(schema), do: schema

  # Every property name, at any depth, of a request schema.
  defp field_names(schema) do
    schema = resolve(schema)
    own = Enum.flat_map(schema["properties"] || %{}, fn {name, sub} -> [name | field_names(sub)] end)
    nested = if(schema["items"], do: field_names(schema["items"]), else: [])
    own ++ nested ++ Enum.flat_map(schema["anyOf"] || [], &field_names/1)
  end

  # Every enum value, at any depth, of a request schema.
  defp enum_values(nil), do: []

  defp enum_values(schema) do
    schema = resolve(schema)

    (schema["enum"] || []) ++
      if(schema["items"], do: enum_values(schema["items"]), else: []) ++
      Enum.flat_map(schema["anyOf"] || [], &enum_values/1) ++
      Enum.flat_map(Map.values(schema["properties"] || %{}), &enum_values/1)
  end

  # Every property name in the document: schemas, request and response bodies, webhook payloads.
  defp property_names do
    schemas = Map.values(spec()["components"]["schemas"])

    bodies =
      for {_name, operations} <- Map.to_list(spec()["paths"]) ++ Map.to_list(spec()["webhooks"] || %{}),
          {_method, %{} = operation} <- operations,
          content <- [get_in(operation, ["requestBody", "content"]) | response_contents(operation)],
          is_map(content),
          {_type, %{"schema" => schema}} <- content,
          do: schema

    Enum.flat_map(schemas ++ bodies, &names/1)
  end

  defp response_contents(operation) do
    for {_status, response} <- operation["responses"] || %{}, do: response["content"]
  end

  defp names(%{} = schema) do
    own = Enum.flat_map(schema["properties"] || %{}, fn {name, sub} -> [name | names(sub)] end)

    nested =
      Enum.flat_map(["items", "additionalProperties", "not"], &names(schema[&1])) ++
        Enum.flat_map(["oneOf", "anyOf", "allOf"], fn key -> Enum.flat_map(schema[key] || [], &names/1) end)

    own ++ nested
  end

  defp names(_other), do: []
end
