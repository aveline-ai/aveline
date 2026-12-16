defmodule Aveline.MixProject do
  use Mix.Project

  def project do
    [
      app: :aveline,
      version: "2.0.0-dev",
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      listeners: [Phoenix.CodeReloader],
      aliases: aliases(),
      deps: deps(),
      # `mix hex.audit` (bin/check --all). Each ignored advisory says why it
      # cannot reach this app; remove the line when a fixed release ships.
      hex: [
        ignore_advisories: [
          # cloak's AES-CTR cipher has no authentication. Aveline.Vault uses
          # only Cloak.Ciphers.AES.GCM (authenticated); CTR is never configured.
          "EEF-CVE-2026-95105",
          # cloak_ecto's PBKDF2 field ignores its iteration count. Aveline
          # declares no PBKDF2 field (Aveline.Encrypted.Binary is AES-GCM).
          "EEF-CVE-2026-94206",
          # postgrex spends CPU encoding a Decimal query parameter with a huge
          # exponent. Aveline passes no Decimal as a parameter (they only come
          # back from queries, Aveline.Queries.Runner), and decimal 3.x refuses
          # such exponents when it parses. The fix is in 0.23.1, held back on
          # purpose: there a hostile database server chooses how long the SCRAM
          # sign-in computes, on the only dirty scheduler, and people do type in
          # the servers Queries connects to. Remove this line with that upgrade.
          "EEF-CVE-2026-139965"
        ]
      ]
    ]
  end

  def application do
    [
      mod: {Aveline.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  # Test helpers live in test_support/, compiled only for tests.
  defp elixirc_paths(:test), do: ["lib", "test_support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:phoenix, "~> 1.8"},
      {:phoenix_ecto, "~> 4.6"},
      {:phoenix_html, "~> 4.2"},
      {:ecto_sql, "~> 3.12"},
      # 0.23.0 is retired: stay on the 0.22 line for now.
      {:postgrex, "~> 0.22.4"},
      # Encryption at rest for the secrets a workspace must use, not just
      # verify (a connection's password, PR 6).
      {:cloak_ecto, "~> 1.3"},
      # The sign-in mail: Postmark through Req in production, a local
      # mailbox in development, the test adapter under `mix test`.
      {:swoosh, "~> 1.17"},
      {:req, "~> 0.5"},
      {:telemetry_metrics, "~> 1.1"},
      {:telemetry_poller, "~> 1.1"},
      {:jason, "~> 1.4"},
      {:bandit, "~> 1.6"},
      {:tailwind, "~> 0.3", runtime: Mix.env() == :dev}
    ]
  end

  defp aliases do
    [
      setup: ["deps.get", "cmd npm ci", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["tailwind.install --if-missing"],
      "assets.build": ["tailwind aveline", "cmd --cd assets node build.js"],
      "assets.deploy": [
        "tailwind aveline --minify",
        "cmd --cd assets node build.js --deploy",
        "phx.digest"
      ]
    ]
  end
end
