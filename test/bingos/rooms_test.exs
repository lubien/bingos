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
end
