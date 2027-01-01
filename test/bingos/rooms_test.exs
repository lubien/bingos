defmodule Bingos.RoomsTest do
  use ExUnit.Case, async: true
  alias Bingos.Rooms

  @old_card %{
    "id" => "a1",
    "name" => "Cartela 0427",
    "nums" => [
      3,
      22,
      34,
      48,
      61,
      7,
      18,
      41,
      52,
      70,
      11,
      25,
      0,
      57,
      66,
      1,
      29,
      38,
      46,
      73,
      14,
      16,
      44,
      59,
      62
    ]
  }
  @full_card %{
    "id" => "b2",
    "name" => "Cartela 25",
    "nums" => [
      5,
      17,
      31,
      47,
      64,
      9,
      20,
      36,
      50,
      68,
      2,
      27,
      40,
      55,
      71,
      13,
      24,
      33,
      49,
      63,
      6,
      30,
      43,
      58,
      75
    ]
  }

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Bingos.Repo)
    {:ok, %{"token" => host, "room" => room}} = Rooms.create()
    {:ok, %{"token" => guest}} = Rooms.join(room["code"], nil)
    %{code: room["code"], host: host, guest: guest}
  end

  test "creator is the host with sensible defaults", %{code: code, host: host} do
    {:ok, %{"room" => room}} = Rooms.get(code, host)
    assert room["host"] and room["canCall"]
    assert room["free"] == true and room["open"] == false
    assert room["rules"] == %{"row" => true, "col" => true, "diag" => false, "full" => false}
    assert Rooms.valid_code?(code)
  end

  test "joining again with a valid token reuses the player", %{code: code, guest: guest} do
    {:ok, res} = Rooms.join(code, guest)
    refute Map.has_key?(res, "token")
    assert length(res["room"]["players"]) == 2
  end

  test "tokens never leak into the room view", %{code: code, guest: guest} do
    {:ok, res} = Rooms.get(code, guest)
    refute Jason.encode!(res) =~ guest
  end

  test "only the host calls numbers unless calling is open", %{
    code: code,
    host: host,
    guest: guest
  } do
    assert {:error, 403, _} = Rooms.act(code, guest, "call", %{"op" => "add", "n" => 5})
    assert {:error, 403, _} = Rooms.act(code, guest, "settings", %{"open" => true})
    {:ok, _} = Rooms.act(code, host, "settings", %{"open" => true})
    {:ok, %{"room" => room}} = Rooms.act(code, guest, "call", %{"op" => "add", "n" => 5})
    assert room["called"] == [5]
  end

  test "call ops", %{code: code, host: host} do
    call = fn body ->
      {:ok, %{"room" => r}} = Rooms.act(code, host, "call", body)
      r["called"]
    end

    assert call.(%{"op" => "add", "n" => 5}) == [5]
    assert call.(%{"op" => "add", "n" => "12"}) == [5, 12]
    assert call.(%{"op" => "add", "n" => 5}) == [5, 12]
    assert call.(%{"op" => "toggle", "n" => 5}) == [12]
    assert call.(%{"op" => "toggle", "n" => 70}) == [12, 70]
    assert call.(%{"op" => "undo"}) == [12]
    assert call.(%{"op" => "reset"}) == []
    assert {:error, 400, _} = Rooms.act(code, host, "call", %{"op" => "add", "n" => 76})
    assert {:error, 400, _} = Rooms.act(code, host, "call", %{"op" => "nope"})
  end

  test "cards are validated and owned by their player", %{code: code, host: host, guest: guest} do
    {:ok, _} = Rooms.act(code, guest, "card", @old_card)
    {:ok, _} = Rooms.act(code, guest, "card", @full_card)
    {:ok, %{"room" => room}} = Rooms.act(code, host, "card", @old_card)
    cards = Map.new(room["players"], &{&1["id"], length(&1["cards"])})
    assert Enum.sort(Map.values(cards)) == [1, 2]

    bad = fn nums -> Rooms.act(code, guest, "card", %{@full_card | "nums" => nums}) end

    assert {:error, 400, "number out of column range"} =
             bad.(List.replace_at(@full_card["nums"], 12, 60))

    assert {:error, 400, "repeated number"} = bad.(List.replace_at(@full_card["nums"], 5, 5))
    assert {:error, 400, _} = bad.(Enum.take(@full_card["nums"], 24))
    assert {:error, 403, _} = Rooms.act(code, nil, "card", @old_card)

    {:ok, %{"room" => room}} = Rooms.act(code, guest, "card-delete", %{"id" => "b2"})
    me = Enum.find(room["players"], &(&1["id"] == room["me"]))
    assert Enum.map(me["cards"], & &1["id"]) == ["a1"]
  end

  test "host settings: rules, free center", %{code: code, host: host} do
    {:ok, %{"room" => room}} =
      Rooms.act(code, host, "settings", %{
        "rules" => %{"diag" => true, "row" => false},
        "free" => false
      })

    assert room["rules"] == %{"row" => false, "col" => true, "diag" => true, "full" => false}
    assert room["free"] == false
  end

  test "rename", %{code: code, guest: guest} do
    {:ok, %{"room" => room}} = Rooms.act(code, guest, "me", %{"name" => "  Ana  "})
    assert Enum.find(room["players"], &(&1["id"] == room["me"]))["name"] == "Ana"
  end

  test "unknown rooms and actions" do
    assert {:error, 404, _} = Rooms.get("ZZZZZZ", nil)
    assert {:error, 404, _} = Rooms.join("ZZZZZZ", nil)
  end

  test "unknown action is a 404", %{code: code, host: host} do
    assert {:error, 404, _} = Rooms.act(code, host, "explode", %{})
  end

  test "simultaneous lines keep their call across late cards and later draws", %{
    code: code,
    host: host,
    guest: guest
  } do
    {:ok, _} = Rooms.act(code, host, "card", @old_card)
    for n <- Enum.take(@old_card["nums"], 5), do: draw(code, host, n)
    {:ok, %{"room" => room}} = Rooms.act(code, guest, "card", @old_card)
    assert Map.values(room["wins"]) == [5, 5]
    assert draw(code, host, 72)["wins"] == room["wins"]
    {:ok, _} = Rooms.act(code, host, "call", %{"op" => "undo"})
    {:ok, %{"room" => room}} = Rooms.act(code, host, "call", %{"op" => "undo"})
    assert room["wins"] == %{}
    assert Map.values(draw(code, host, 61)["wins"]) == [9, 9]
  end

  test "only the host can block and release players, even in open rooms", %{
    code: code,
    host: host,
    guest: guest
  } do
    {:ok, %{"room" => room}} = Rooms.join(code, guest)
    target = %{"id" => room["me"]}
    {:ok, _} = Rooms.act(code, host, "settings", %{"open" => true})
    assert {:error, 403, _} = Rooms.act(code, guest, "block", target)
    assert {:error, 400, _} = Rooms.act(code, host, "block", %{"id" => "missing"})
    assert {:error, 400, _} = Rooms.act(code, host, "block", %{"id" => hd(room["players"])["id"]})
    {:ok, _} = Rooms.act(code, guest, "card", @old_card)
    for n <- Enum.take(@old_card["nums"], 5), do: draw(code, host, n)
    {:ok, %{"room" => blocked}} = Rooms.act(code, host, "block", target)
    assert blocked["wins"] == %{}
    assert {:error, 403, _} = Rooms.act(code, guest, "call", %{"op" => "reset"})
    {:ok, _} = Rooms.act(code, guest, "card", %{@old_card | "id" => "new"})
    {:ok, %{"room" => again}} = Rooms.join(code, guest)
    assert List.last(again["players"])["blocked"]
    assert draw(code, host, 72)["wins"] == %{}
    {:ok, %{"room" => reset}} = Rooms.act(code, host, "call", %{"op" => "reset"})
    refute List.last(reset["players"])["blocked"]
    for n <- Enum.take(@old_card["nums"], 4), do: draw(code, host, n)
    assert map_size(draw(code, host, 61)["wins"]) == 2
  end

  test "server scores enabled patterns with and without a free center", %{code: code, host: host} do
    {:ok, _} = Rooms.act(code, host, "card", @full_card)
    for n <- [5, 20, 49, 75], do: draw(code, host, n)
    {:ok, %{"room" => room}} = Rooms.get(code, host)
    assert room["wins"] == %{}

    rules = %{"diag" => true, "full" => true}
    {:ok, %{"room" => room}} = Rooms.act(code, host, "settings", %{"rules" => rules})
    assert Map.values(room["wins"]) == [4]
    {:ok, %{"room" => room}} = Rooms.act(code, host, "settings", %{"free" => false})
    assert room["wins"] == %{}
    for n <- @full_card["nums"], do: draw(code, host, n)
    {:ok, %{"room" => room}} = Rooms.get(code, host)
    assert map_size(room["wins"]) == 13
  end

  test "manual blocks survive reconnects and resets and exclude every pattern from ties", %{
    code: code,
    host: host,
    guest: guest
  } do
    {:ok, %{"room" => guest_room}} = Rooms.act(code, guest, "card", @full_card)
    target = %{"id" => guest_room["me"]}
    {:ok, _} = Rooms.act(code, host, "card", @full_card)
    {:ok, _} = Rooms.act(code, host, "block-manual", target)
    assert {:error, 409, _} = Rooms.act(code, host, "block", target)

    for free <- [true, false] do
      {:ok, _} = Rooms.act(code, host, "call", %{"op" => "reset"})

      {:ok, _} =
        Rooms.act(code, host, "settings", %{
          "free" => free,
          "rules" => %{"diag" => true, "full" => true}
        })

      for n <- @full_card["nums"], do: draw(code, host, n)
      {:ok, %{"room" => room}} = Rooms.join(code, guest)
      player = List.last(room["players"])
      assert player["blocked"] and player["manualBlock"]
      assert map_size(room["wins"]) == 13

      assert Enum.all?(
               Map.keys(room["wins"]),
               &String.starts_with?(&1, hd(room["players"])["id"] <> ":")
             )
    end

    {:ok, %{"room" => room}} = Rooms.act(code, host, "unblock", target)
    assert map_size(room["wins"]) == 26
    refute List.last(room["players"])["blocked"]
    {:ok, %{"room" => room}} = Rooms.act(code, host, "block", target)
    assert map_size(room["wins"]) == 13
    refute List.last(room["players"])["manualBlock"]
    {:ok, %{"room" => room}} = Rooms.act(code, host, "unblock", target)
    assert map_size(room["wins"]) == 26
  end

  test "moderation is scoped to the host and a guest of this room", %{
    code: code,
    host: host,
    guest: guest
  } do
    {:ok, %{"room" => other}} = Rooms.create()
    {:ok, %{"room" => room}} = Rooms.act(code, host, "settings", %{"open" => true})

    for action <- ~w(block block-manual unblock remove-player) do
      target = %{"id" => List.last(room["players"])["id"], "name" => ""}
      assert {:error, 403, _} = Rooms.act(code, guest, action, target)
      assert {:error, 403, _} = Rooms.act(other["code"], host, action, target)

      for id <- [nil, %{}, room["me"], other["me"]] do
        assert {:error, 400, _} = Rooms.act(code, host, action, %{target | "id" => id})
      end
    end
  end

  test "removal revokes membership, preserves other wins and allows fresh entry", %{
    code: code,
    host: host,
    guest: guest
  } do
    {:ok, _} = Rooms.act(code, host, "card", @old_card)
    {:ok, _} = Rooms.act(code, guest, "card", @old_card)
    for n <- Enum.take(@old_card["nums"], 5), do: draw(code, host, n)
    {:ok, %{"room" => before}} = Rooms.act(code, guest, "me", %{"name" => "Ana"})
    target = %{"id" => before["me"], "name" => "Ana"}
    assert {:error, 409, _} = Rooms.act(code, host, "remove-player", %{target | "name" => "Bia"})
    {:ok, %{"room" => after_room}} = Rooms.act(code, host, "remove-player", target)
    assert after_room["called"] == before["called"]
    assert after_room["players"] == [hd(before["players"])]

    assert after_room["wins"] ==
             Map.reject(before["wins"], fn {k, _} -> String.starts_with?(k, target["id"]) end)

    assert {:ok, %{"room" => %{"me" => nil}}} = Rooms.get(code, guest)
    assert {:error, 403, _} = Rooms.join(code, guest)
    assert {:error, 403, _} = Rooms.act(code, guest, "card", @old_card)
    assert {:ok, %{"room" => fresh}} = Rooms.join(code, nil)
    assert fresh["me"] != before["me"]
    assert List.last(fresh["players"])["cards"] == []
  end

  defp draw(code, host, n) do
    {:ok, %{"room" => room}} = Rooms.act(code, host, "call", %{"op" => "add", "n" => n})
    room
  end
end
