import Config

config :bingos, port: String.to_integer(System.get_env("PORT", "8080"))

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise "DATABASE_URL is missing, e.g. postgres://user:pass@host/db"

  config :bingos, Bingos.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE", "5")),
    socket_options: if(System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: [])
end
