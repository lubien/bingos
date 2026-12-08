defmodule Bingos.Presence do
  @moduledoc "Who was seen recently in each room. In memory only; polls keep it fresh."
  use GenServer

  @table __MODULE__
  @online_secs 20

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  def touch(code, player_id), do: :ets.insert(@table, {{code, player_id}, now()})

  def online?(code, player_id) do
    case :ets.lookup(@table, {code, player_id}) do
      [{_, seen}] -> now() - seen < @online_secs
      [] -> false
    end
  end

  @impl true
  def init(_) do
    :ets.new(@table, [
      :named_table,
      :public,
      :set,
      read_concurrency: true,
      write_concurrency: true
    ])

    :timer.send_interval(:timer.minutes(10), :sweep)
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    cutoff = now() - 3600
    :ets.select_delete(@table, [{{:_, :"$1"}, [{:<, :"$1", cutoff}], [true]}])
    {:noreply, state}
  end

  defp now, do: System.monotonic_time(:second)
end
