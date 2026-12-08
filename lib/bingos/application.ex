defmodule Bingos.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    children = [Bingos.Repo, Bingos.Presence] ++ web()
    Supervisor.start_link(children, strategy: :one_for_one, name: Bingos.Supervisor)
  end

  defp web do
    if Application.get_env(:bingos, :start_server, true),
      do: [{Bandit, plug: Bingos.Router, port: Application.fetch_env!(:bingos, :port)}],
      else: []
  end
end
