defmodule Bingos.RouterTest do
  use ExUnit.Case, async: true
  import Plug.Test
  import Plug.Conn

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Bingos.Repo)
  end

  defp call(method, path, body \\ nil, token \\ nil) do
    conn =
      conn(method, path, body && Jason.encode!(body))
      |> put_req_header("content-type", "application/json")

    conn = if token, do: put_req_header(conn, "x-player-token", token), else: conn
    Bingos.Router.call(conn, Bingos.Router.init([]))
  end

  test "serves the frontend for any page path" do
    for path <- ["/", "/rooms/ABCDEF"] do
      conn = call(:get, path)
      assert conn.status == 200 and conn.resp_body =~ "Lubien Bingos"
    end
  end

  test "create, join, act and read a room over HTTP" do
    conn = call(:post, "/api/rooms", %{})
    assert %{"token" => host, "room" => %{"code" => code}} = Jason.decode!(conn.resp_body)

    conn = call(:post, "/api/rooms/#{String.downcase(code)}/join", %{})
    assert %{"token" => _guest, "room" => %{"host" => false}} = Jason.decode!(conn.resp_body)

    conn = call(:post, "/api/rooms/#{code}/call", %{"op" => "add", "n" => 7}, host)
    assert Jason.decode!(conn.resp_body)["room"]["called"] == [7]

    conn = call(:get, "/api/rooms/#{code}/qr")
    assert conn.status == 200 and conn.resp_body =~ "<svg"
    assert get_resp_header(conn, "content-type") |> hd() =~ "image/svg+xml"
  end

  test "errors are JSON" do
    assert call(:get, "/api/rooms/ZZZZZZ").status == 404
    assert call(:get, "/api/rooms/x!").status == 404
    assert call(:get, "/api/nope").status == 404

    conn =
      conn(:post, "/api/rooms/ABCDEF/join", "{not json")
      |> put_req_header("content-type", "application/json")

    assert_raise Plug.Parsers.ParseError, fn ->
      Bingos.Router.call(conn, Bingos.Router.init([]))
    end
  end
end
