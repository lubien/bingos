defmodule Bingos.Release do
  @moduledoc "Runs migrations from the release: bin/bingos eval Bingos.Release.migrate"
  @app :bingos

  def migrate do
    Application.load(@app)

    for repo <- Application.fetch_env!(@app, :ecto_repos) do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end
end
