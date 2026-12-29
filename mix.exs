defmodule Ria.MixProject do
  use Mix.Project

  @version "0.3.1"
  @source_url "https://github.com/SangRJ/ria"
  @sandbox_url "https://ria-sandbox.onrender.com"

  def project do
    [
      app: :ria,
      version: @version,
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      aliases: aliases(),
      deps: deps(),
      name: "Ria",
      description:
        "R.I.A (Realtime Intelligent Assistant): in-app help that answers from your own help articles, " <>
          "with an optional AI model, a LiveView drawer, an HTTP API for any language and a hand-off to a person.",
      source_url: @source_url,
      homepage_url: @source_url,
      package: package(),
      docs: docs()
    ]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp deps do
    [
      # The model connectors' HTTP client; Phoenix hosts already carry it.
      {:req, "~> 0.5"},
      # Parses answers and articles, which Ria.Markdown renders safely.
      {:earmark_parser, "~> 1.4"},
      # Optional: the help drawer (Ria.Phoenix) compiles only for a host
      # that has LiveView, and the storage helpers (Ria.Ecto) only for one
      # that has Ecto. Phoenix also brings Plug, which Req.Test's stubs use.
      {:phoenix_live_view, "~> 1.1", optional: true},
      # Optional: the HTTP API (Ria.Plug), for frontends that aren't
      # LiveView and systems in other languages.
      {:plug, "~> 1.16", optional: true},
      {:ecto, "~> 3.12", optional: true},
      {:ecto_sql, "~> 3.12", optional: true},
      # The drawer's tests: LiveViewTest's HTML parser.
      {:lazy_html, ">= 0.1.0", only: :test},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false}
    ]
  end

  # What Hex ships: the code, the drawer's stylesheet and scripts, the
  # HTTP API's description (priv/openapi.json) and the guides.
  defp package do
    [
      licenses: ["MIT"],
      links: %{
        "GitHub" => @source_url,
        "Changelog" => "#{@source_url}/blob/main/CHANGELOG.md",
        "Sandbox" => @sandbox_url
      },
      files:
        ~w(lib priv guides mix.exs .formatter.exs package.json README.md CHANGELOG.md LICENSE)
    ]
  end

  defp docs do
    [
      main: "readme",
      source_ref: "v#{@version}",
      extras: [
        "README.md",
        "guides/http-api.md",
        "guides/other-languages.md",
        "CHANGELOG.md",
        "LICENSE"
      ],
      groups_for_extras: [Guides: ~r{guides/}],
      groups_for_modules: [
        "The host": [Ria, Ria.Host, Ria.Principal, Ria.Profile, Ria.Settings, Ria.Provider],
        "Help articles": [Ria.Article, Ria.Knowledge, Ria.Library, Ria.Suggestions],
        Answers: [
          Ria.Answer,
          Ria.Card,
          Ria.Turn,
          Ria.Markdown,
          Ria.Page,
          Ria.Search,
          Ria.Prompt,
          Ria.Pipeline,
          Ria.Policy
        ],
        "Security and people": [
          Ria.Guard,
          Ria.Event,
          Ria.Chat,
          Ria.Chat.Conversation,
          Ria.Chat.Message,
          Ria.Admin
        ],
        Models: [~r/^Ria\.Model/],
        "Phoenix, Plug and Ecto": [~r/^Ria\.Phoenix/, Ria.Plug, Ria.Token, ~r/^Ria\.Ecto/]
      ]
    ]
  end

  defp aliases do
    [
      precommit: [
        "compile --warnings-as-errors",
        "deps.unlock --unused",
        "format --check-formatted",
        "credo --strict",
        "test"
      ]
    ]
  end
end
