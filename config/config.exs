import Config

config :bingos, ecto_repos: [Bingos.Repo]

config :bingos, Bingos.Repo,
  # Fly Managed Postgres sits behind pgbouncer in transaction mode: no named prepared statements
  prepare: :unnamed,
  migration_lock: false

config :logger, level: :info

if config_env() == :dev do
  config :bingos, Bingos.Repo,
    url: System.get_env("DATABASE_URL", "postgres://postgres:postgres@localhost:5432/bingos_dev")
end

if config_env() == :test do
  config :bingos, Bingos.Repo,
    url:
      System.get_env("DATABASE_URL", "postgres://postgres:postgres@localhost:5432/bingos_test"),
    pool: Ecto.Adapters.SQL.Sandbox

  config :bingos, start_server: false
  config :logger, level: :warning
end
