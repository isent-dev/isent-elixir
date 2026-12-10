defmodule Isent.PaginationTest do
  use ExUnit.Case, async: true

  import Isent.TestHelpers

  alias Isent.Webhooks.Deliveries

  defp pages(pages) do
    respond_with(fn %{query: query} ->
      {items, more} = Map.fetch!(pages, query["after"])
      {200, %{"object" => "list", "has_more" => more, "data" => Enum.map(items, &%{"id" => &1})}, []}
    end)
  end

  test "stream/2 walks every page with the last id as the cursor" do
    pages(%{nil => {["em_3", "em_2"], true}, "em_2" => {["em_1"], true}, "em_1" => {[], false}})

    ids = client() |> Isent.Emails.stream(limit: 2) |> Enum.map(& &1.id)
    assert ids == ["em_3", "em_2", "em_1"]

    assert [first, second, third] = requests()
    assert first.query == %{"limit" => "2"}
    assert second.query == %{"limit" => "2", "after" => "em_2"}
    assert third.query == %{"limit" => "2", "after" => "em_1"}
  end

  test "stops when has_more is false" do
    pages(%{nil => {["con_2", "con_1"], false}})
    assert client() |> Isent.Contacts.stream() |> Enum.count() == 2
    assert length(requests()) == 1
  end

  test "is lazy: pages are fetched only when needed" do
    pages(%{nil => {["sup_2"], true}, "sup_2" => {["sup_1"], false}})
    assert [%{id: "sup_2"}] = client() |> Isent.Suppressions.stream(%{reason: "bounce"}) |> Enum.take(1)
    assert [%{query: %{"reason" => "bounce"}}] = requests()
  end

  test "starts after the given cursor, with the default client" do
    pages(%{"bc_9" => {["bc_8"], false}})
    assert [%{id: "bc_8"}] = Enum.to_list(Isent.Broadcasts.stream(after: "bc_9"))
  end

  test "nested resources stream too" do
    pages(%{nil => {["del_1"], false}})
    assert [%{id: "del_1"}] = client() |> Deliveries.stream("wh_1") |> Enum.to_list()
    assert [%{path: "/v1/webhooks/wh_1/deliveries"}] = requests()
  end

  test "raises the error when a page fails" do
    respond(401, %{"statusCode" => 401, "name" => "invalid_api_key", "message" => "Bad key."})

    error = assert_raise Isent.Error, fn -> client() |> Isent.Emails.stream() |> Enum.to_list() end
    assert error.name == :invalid_api_key
  end

  test "only paginated lists have a stream" do
    for module <- [Isent.Emails, Isent.Contacts, Isent.Broadcasts, Isent.Suppressions, Deliveries] do
      Code.ensure_loaded!(module)
      assert function_exported?(module, :stream, 2)
    end

    for module <- [Isent.Domains, Isent.ApiKeys, Isent.Segments, Isent.Topics, Isent.Templates, Isent.Webhooks] do
      Code.ensure_loaded!(module)
      refute function_exported?(module, :stream, 1)
    end
  end
end
