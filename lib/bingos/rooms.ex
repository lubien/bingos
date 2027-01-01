defmodule Bingos.Rooms do
  @moduledoc """
  Room-based 75-ball bingo.

  A room is one jsonb document (see `Bingos.Room`). Players are anonymous: joining
  hands the browser a secret token, and the creator's player is the host. Every
  change runs inside a transaction holding a row lock, so concurrent players never
  overwrite each other.
  """
  import Ecto.Query
  alias Bingos.{Presence, Repo, Room}

  @default_rules %{"row" => true, "col" => true, "diag" => false, "full" => false}
  @code_chars ~c"ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
  @max_players 300
  @max_cards 40

  def valid_code?(code), do: Regex.match?(~r/^[A-Z0-9]{4,12}$/, code)

  # ---------- public API: every function returns {:ok, map} | {:error, status, message} ----------

  def create do
    code = unique_code()

    {player_id, token, data} =
      new_player(%{
        "called" => [],
        "rules" => @default_rules,
        "open" => false,
        "free" => true,
        "players" => %{},
        "seq" => 0,
        "created" => System.os_time(:second)
      })

    data = Map.put(data, "host", player_id)
    Repo.insert!(%Room{code: code, data: data})
    Presence.touch(code, player_id)
    {:ok, %{"token" => token, "room" => view(code, data, player_id)}}
  end

  def get(code, token) do
    case Repo.get(Room, code) do
      nil ->
        {:error, 404, "room not found"}

      %Room{data: data} ->
        player_id = player_for(data, token)
        if player_id, do: Presence.touch(code, player_id)
        {:ok, %{"room" => view(code, data, player_id)}}
    end
  end

  def join(code, token) do
    with_room(code, token, fn data, player_id ->
      cond do
        player_id ->
          {data, player_id, %{}}

        token not in [nil, ""] ->
          fail(403, "player no longer in room")

        map_size(data["players"]) >= @max_players ->
          fail(403, "room is full")

        true ->
          {player_id, token, data} = new_player(data)
          {data, player_id, %{"token" => token}}
      end
    end)
  end

  def act(code, token, action, body) do
    with_room(code, token, fn data, player_id ->
      if is_nil(player_id), do: fail(403, "join the room first")
      updated = apply_action(data, player_id, action, body)
      updated = if updated == data or action == "me", do: updated, else: score(updated)
      {updated, player_id, %{}}
    end)
  end

  # ---------- actions ----------

  defp apply_action(data, me, "me", body) do
    put_in(
      data,
      ["players", me, "name"],
      body |> Map.get("name") |> str() |> String.trim() |> String.slice(0, 40)
    )
  end

  defp apply_action(data, me, "card", body) do
    card = clean_card(body)
    cards = data["players"][me]["cards"]

    cards =
      case Enum.find_index(cards, &(&1["id"] == card["id"])) do
        nil when length(cards) >= @max_cards -> fail(400, "too many cards")
        nil -> cards ++ [card]
        idx -> List.replace_at(cards, idx, card)
      end

    put_in(data, ["players", me, "cards"], cards)
  end

  defp apply_action(data, me, "card-delete", body) do
    id = str(body["id"])

    update_in(data, ["players", me, "cards"], fn cards ->
      Enum.reject(cards, &(&1["id"] == id))
    end)
  end

  defp apply_action(data, me, action, body)
       when action in ~w(block block-manual unblock remove-player) do
    unless me == data["host"], do: fail(403, "only the host can manage players")
    id = body["id"]
    player = data["players"][id]
    if id == me or is_nil(player), do: fail(400, "invalid player")

    case action do
      "block" ->
        if player["blocked"] == "manual", do: fail(409, "unblock player first")
        put_in(data, ["players", id, "blocked"], true)

      "block-manual" ->
        put_in(data, ["players", id, "blocked"], "manual")

      "unblock" ->
        update_in(data, ["players", id], &Map.delete(&1, "blocked"))

      "remove-player" ->
        if body["name"] != player["name"], do: fail(409, "player name changed")
        update_in(data, ["players"], &Map.delete(&1, id))
    end
  end

  defp apply_action(data, me, "call", body) do
    unless can_call?(data, me), do: fail(403, "only the host can call numbers")
    called = data["called"]

    called =
      case body["op"] do
        op when op in ~w(add remove toggle) ->
          n = int!(body["n"])
          unless n in 1..75, do: fail(400, "1-75 only")

          cond do
            n in called and op != "add" -> List.delete(called, n)
            n not in called and op != "remove" -> called ++ [n]
            true -> called
          end

        "undo" ->
          Enum.drop(called, -1)

        "reset" ->
          []

        _ ->
          fail(400, "bad op")
      end

    cond do
      body["op"] == "reset" ->
        unless me == data["host"], do: fail(403, "only the host can reset")

        data
        |> Map.put("called", [])
        |> Map.update("callId", 1, &(&1 + 1))
        |> Map.update!("players", fn players ->
          Map.new(players, fn {id, p} ->
            {id, if(p["blocked"] == true, do: Map.delete(p, "blocked"), else: p)}
          end)
        end)

      called == data["called"] ->
        data

      true ->
        data |> Map.put("called", called) |> Map.update("callId", 1, &(&1 + 1))
    end
  end

  defp apply_action(data, me, "settings", body) do
    unless me == data["host"], do: fail(403, "only the host can change settings")

    data
    |> then(fn d ->
      if Map.has_key?(body, "rules") do
        r = if is_map(body["rules"]), do: body["rules"], else: %{}

        Map.put(
          d,
          "rules",
          Map.new(@default_rules, fn {k, v} -> {k, truthy?(Map.get(r, k, v))} end)
        )
      else
        d
      end
    end)
    |> put_flag(body, "open")
    |> put_flag(body, "free")
  end

  defp apply_action(_data, _me, _action, _body), do: fail(404, "not found")

  defp put_flag(data, body, key),
    do: if(Map.has_key?(body, key), do: Map.put(data, key, truthy?(body[key])), else: data)

  # ---------- helpers ----------

  @lines %{
    "row" => for(i <- 0..4, do: Enum.to_list((5 * i)..(5 * i + 4))),
    "col" => for(i <- 0..4, do: Enum.take_every(i..24, 5)),
    "diag" => [[0, 6, 12, 18, 24], [4, 8, 12, 16, 20]],
    "full" => [Enum.to_list(0..24)]
  }

  # Keep the call that first completed each line, even across separate card
  # submissions or several calls between two browser polls.
  defp score(data) do
    called = MapSet.new(data["called"])
    free = Map.get(data, "free", true)

    lines =
      for {rule, patterns} <- @lines,
          data["rules"][rule],
          cells <- patterns,
          do: {Enum.join(cells, "."), cells}

    wins =
      for {id, player} <- data["players"],
          !player["blocked"],
          card <- player["cards"],
          key = id <> ":" <> card["id"],
          nums = List.to_tuple(card["nums"]),
          {line, cells} <- lines,
          Enum.all?(cells, fn i -> (free and i == 12) or MapSet.member?(called, elem(nums, i)) end),
          into: %{} do
        signature = key <> ":" <> line
        {signature, data["wins"][signature] || Map.get(data, "callId", 0)}
      end

    Map.put(data, "wins", wins)
  end

  defp with_room(code, token, fun) do
    Repo.transaction(fn ->
      room = Repo.one(from r in Room, where: r.code == ^code, lock: "FOR UPDATE")
      if is_nil(room), do: Repo.rollback({404, "room not found"})

      try do
        {data, player_id, extra} = fun.(room.data, player_for(room.data, token))

        data =
          if data != room.data do
            data = Map.update(data, "revision", 1, &(&1 + 1))
            room |> Ecto.Changeset.change(data: data) |> Repo.update!(force: true)
            data
          else
            data
          end

        if player_id, do: Presence.touch(code, player_id)
        Map.put(extra, "room", view(code, data, player_id))
      catch
        {:http_error, status, msg} -> Repo.rollback({status, msg})
      end
    end)
    |> case do
      {:ok, result} -> {:ok, result}
      {:error, {status, msg}} -> {:error, status, msg}
    end
  end

  defp fail(status, msg), do: throw({:http_error, status, msg})

  defp view(code, data, me) do
    players =
      data["players"]
      |> Enum.sort_by(fn {_id, p} -> p["n"] end)
      |> Enum.map(fn {id, p} ->
        %{
          "id" => id,
          "name" => p["name"],
          "n" => p["n"],
          "cards" => p["cards"],
          "blocked" => !!p["blocked"],
          "manualBlock" => p["blocked"] == "manual",
          "online" => Presence.online?(code, id),
          "host" => id == data["host"]
        }
      end)

    %{
      "code" => code,
      "revision" => Map.get(data, "revision", 0),
      "wins" => Map.get_lazy(data, "wins", fn -> score(data)["wins"] end),
      "called" => data["called"],
      "rules" => data["rules"],
      "open" => Map.get(data, "open", false),
      "free" => Map.get(data, "free", true),
      "players" => players,
      "me" => me,
      "host" => not is_nil(me) and me == data["host"],
      "canCall" => can_call?(data, me)
    }
  end

  defp can_call?(_data, nil), do: false
  defp can_call?(data, me), do: me == data["host"] or Map.get(data, "open", false) == true

  defp player_for(_data, token) when token in [nil, ""], do: nil

  defp player_for(data, token) do
    Enum.find_value(data["players"], fn {id, p} ->
      if Plug.Crypto.secure_compare(p["token"], token), do: id
    end)
  end

  defp new_player(data) do
    seq = Map.get(data, "seq", 0) + 1

    id =
      Stream.repeatedly(fn -> hex(4) end) |> Enum.find(&(not Map.has_key?(data["players"], &1)))

    token = :crypto.strong_rand_bytes(18) |> Base.url_encode64(padding: false)

    player = %{
      "token" => token,
      "name" => "",
      "n" => seq,
      "joined" => System.os_time(:second),
      "cards" => []
    }

    {id, token, data |> Map.put("seq", seq) |> put_in(["players", id], player)}
  end

  defp unique_code do
    Enum.find_value(1..20, fn _ ->
      code = for _ <- 1..6, into: "", do: <<Enum.random(@code_chars)>>
      unless Repo.exists?(from r in Room, where: r.code == ^code), do: code
    end) || raise "could not find a free room code"
  end

  # cartelas are stored row-major (index = row * 5 + col); 0 at index 12 = free space
  defp clean_card(c) do
    nums = c["nums"]
    unless is_list(nums) and length(nums) == 25, do: fail(400, "card needs 25 numbers")
    nums = Enum.map(nums, &int!/1)

    nums
    |> Enum.with_index()
    |> Enum.each(fn
      {0, 12} ->
        :ok

      {n, i} ->
        lo = rem(i, 5) * 15 + 1
        unless n in lo..(lo + 14), do: fail(400, "number out of column range")
    end)

    filled = Enum.reject(nums, &(&1 == 0))
    if length(Enum.uniq(filled)) != length(filled), do: fail(400, "repeated number")

    id = c["id"] |> str() |> String.replace(~r/[^A-Za-z0-9_-]/, "") |> String.slice(0, 40)
    if id == "", do: fail(400, "bad card id")
    card = %{"id" => id, "name" => c["name"] |> str() |> String.slice(0, 40), "nums" => nums}

    if is_boolean(c["customName"]),
      do: Map.put(card, "customName", c["customName"]),
      else: card
  end

  defp int!(n) when is_integer(n), do: n
  defp int!(n) when is_float(n), do: trunc(n)

  defp int!(n) when is_binary(n) do
    case Integer.parse(String.trim(n)) do
      {i, ""} -> i
      _ -> fail(400, "bad number")
    end
  end

  defp int!(_), do: fail(400, "bad number")

  defp str(v) when is_binary(v), do: v
  defp str(v) when is_integer(v), do: Integer.to_string(v)
  defp str(_), do: ""

  defp truthy?(v), do: v not in [nil, false, 0, "", [], %{}]

  defp hex(bytes), do: :crypto.strong_rand_bytes(bytes) |> Base.encode16(case: :lower)
end
