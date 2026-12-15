defmodule Isent.MixProject do
  use Mix.Project

  @version "1.2.0"
  @source_url "https://github.com/isent-dev/isent-elixir"

  def project do
    [
      app: :isent,
      version: @version,
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      name: "isent",
      description: "The official Elixir SDK for the isent email API, with webhook verification and a Swoosh adapter.",
      source_url: @source_url,
      homepage_url: "https://isent.dev",
      package: package(),
      docs: docs(),
      dialyzer: [
        plt_add_apps: [:swoosh, :ex_unit, :mix],
        plt_local_path: "priv/plts",
        plt_core_path: "priv/plts",
        flags: [:error_handling, :extra_return, :missing_return, :underspecs]
      ]
    ]
  end

  def cli do
    [preferred_envs: ["test.contract": :test]]
  end

  def application do
    [extra_applications: [:logger, :crypto]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:req, "~> 0.5"},
      {:jason, "~> 1.4"},
      {:mime, "~> 2.0"},
      {:swoosh, "~> 1.16", optional: true},
      {:plug, "~> 1.15", only: :test},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
    ]
  end

  defp aliases do
    ["test.contract": ["test --only contract"]]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{
        "GitHub" => "#{@source_url}",
        "Changelog" => "#{@source_url}/blob/main/CHANGELOG.md",
        "API reference" => "https://isent.dev/docs"
      },
      files: ~w(lib mix.exs README.md CHANGELOG.md LICENSE .formatter.exs)
    ]
  end

  defp docs do
    [
      main: "readme",
      source_ref: "main",
      source_url_pattern: "#{@source_url}/blob/main/%{path}#L%{line}",
      extras: ["README.md", "CHANGELOG.md"],
      groups_for_modules: [
        Client: [Isent, Isent.Client, Isent.Error, Isent.Response, Isent.Attachment],
        "Responses with a secret": [Isent.ApiKeyCreated, Isent.WebhookWithSecret],
        Resources: [
          Isent.Emails,
          Isent.ReceivedEmails,
          Isent.ReceivedEmails.Attachments,
          Isent.Domains,
          Isent.ApiKeys,
          Isent.Contacts,
          Isent.Contacts.Topics,
          Isent.Segments,
          Isent.Segments.Contacts,
          Isent.Topics,
          Isent.Broadcasts,
          Isent.Templates,
          Isent.Events,
          Isent.Webhooks,
          Isent.Webhooks.Deliveries,
          Isent.Suppressions
        ],
        Integrations: [Swoosh.Adapters.Isent]
      ]
    ]
  end
end
