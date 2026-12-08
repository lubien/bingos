defmodule Bingos.MixProject do
  use Mix.Project

  def project do
    [
      app: :bingos,
      version: "0.1.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: [test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]],
      releases: [bingos: [include_executables_for: [:unix]]]
    ]
  end

  def application do
    [extra_applications: [:logger, :crypto], mod: {Bingos.Application, []}]
  end

  defp deps do
    [
      {:bandit, "~> 1.5"},
      {:plug, "~> 1.16"},
      {:jason, "~> 1.4"},
      {:ecto_sql, "~> 3.12"},
      {:postgrex, "~> 0.19"},
      {:eqrcode, "~> 0.1.10"}
    ]
  end
end
