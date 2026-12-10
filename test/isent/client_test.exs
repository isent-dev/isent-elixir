defmodule Isent.ClientTest do
  # Changes the application and OS environment: not async.
  use ExUnit.Case, async: false

  alias Isent.Client

  setup do
    saved = Application.get_all_env(:isent)
    env = System.get_env("ISENT_API_KEY")

    on_exit(fn ->
      for {key, _} <- Application.get_all_env(:isent), do: Application.delete_env(:isent, key)
      for {key, value} <- saved, do: Application.put_env(:isent, key, value)
      if env, do: System.put_env("ISENT_API_KEY", env), else: System.delete_env("ISENT_API_KEY")
    end)
  end

  test "defaults" do
    Application.delete_env(:isent, :base_url)
    client = Client.new(api_key: "is_test_1")

    assert client.base_url == "https://api.isent.dev/v1"
    assert client.receive_timeout == 30_000
    assert client.max_retries == 2
  end

  test "options win over the application environment, which wins over ISENT_API_KEY" do
    System.put_env("ISENT_API_KEY", "is_test_env")
    Application.put_env(:isent, :api_key, "is_test_app")
    assert Client.new(api_key: "is_test_opt").api_key == "is_test_opt"
    assert Client.new().api_key == "is_test_app"

    Application.delete_env(:isent, :api_key)
    assert Client.new().api_key == "is_test_env"
    assert Isent.client().api_key == "is_test_env"

    System.delete_env("ISENT_API_KEY")
    assert Client.new().api_key == nil
  end

  test "reads every option from the application environment" do
    Application.put_env(:isent, :receive_timeout, 5_000)
    Application.put_env(:isent, :max_retries, 0)
    Application.put_env(:isent, :base_url, "https://example.test/v1/")

    client = Client.default()
    assert client.receive_timeout == 5_000
    assert client.max_retries == 0
    assert client.base_url == "https://example.test/v1"
  end

  test "inspect hides the API key" do
    inspected = inspect(Client.new(api_key: "is_live_supersecretvalue"))
    assert inspected =~ ~s(api_key: "[redacted]")
    refute inspected =~ "supersecret"
    refute inspected =~ "is_live_"
  end

  test "the default client with no key returns missing_api_key" do
    Application.delete_env(:isent, :api_key)
    System.delete_env("ISENT_API_KEY")

    assert {:error, %Isent.Error{name: :missing_api_key}} = Isent.Emails.send(%{to: "a@example.com"})
  end
end
