defmodule Bingos.Router do
  @moduledoc "JSON API + the single-page frontend (priv/static/index.html)."
  use Plug.Router
  use Plug.ErrorHandler
  alias Bingos.Rooms

  @index_path Path.expand("../../priv/static/index.html", __DIR__)
  @external_resource @index_path
  @index File.read!(@index_path)

  plug Plug.Parsers, parsers: [:json], pass: ["*/*"], json_decoder: Jason, length: 64_000
  plug :match
  plug :dispatch

  get "/healthz", do: json(conn, 200, %{"ok" => true})

  post "/api/rooms", do: reply(conn, Rooms.create())

  get "/api/rooms/:code/qr" do
    with_code(conn, code, fn code ->
      host = header(conn, "x-forwarded-host") || header(conn, "host") || "localhost"
      proto = if header(conn, "x-forwarded-proto") == "https", do: "https", else: "http"

      if Regex.match?(~r/^[A-Za-z0-9.:-]+$/, host) do
        svg =
          "#{proto}://#{host}/rooms/#{code}"
          |> EQRCode.encode()
          |> EQRCode.svg(width: 280, color: "#312e81")

        conn
        |> put_resp_content_type("image/svg+xml")
        |> put_resp_header("cache-control", "no-store")
        |> send_resp(200, svg)
      else
        json(conn, 400, %{"error" => "bad host"})
      end
    end)
  end

  get "/api/rooms/:code", do: with_code(conn, code, &reply(conn, Rooms.get(&1, token(conn))))

  post "/api/rooms/:code/join",
    do: with_code(conn, code, &reply(conn, Rooms.join(&1, token(conn))))

  post "/api/rooms/:code/:action" do
    with_code(conn, code, &reply(conn, Rooms.act(&1, token(conn), action, body(conn))))
  end

  match "/api/*_", do: json(conn, 404, %{"error" => "not found"})

  get _ do
    conn
    |> put_resp_content_type("text/html")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(200, @index)
  end

  match _, do: json(conn, 404, %{"error" => "not found"})

  # ---------- helpers ----------

  defp with_code(conn, code, fun) do
    code = String.upcase(code)

    if Rooms.valid_code?(code),
      do: fun.(code),
      else: json(conn, 404, %{"error" => "room not found"})
  end

  defp token(conn), do: header(conn, "x-player-token")
  defp header(conn, name), do: conn |> get_req_header(name) |> List.first()

  # JSON arrays/scalars land under "_json"; actions only accept objects
  defp body(%{body_params: %{"_json" => _}}), do: %{}
  defp body(%{body_params: params}), do: params

  defp reply(conn, {:ok, body}), do: json(conn, 200, body)
  defp reply(conn, {:error, status, msg}), do: json(conn, status, %{"error" => msg})

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> send_resp(status, Jason.encode!(body))
  end

  @impl Plug.ErrorHandler
  def handle_errors(conn, %{reason: reason}) do
    {status, msg} =
      case reason do
        %Plug.Parsers.ParseError{} -> {400, "bad json"}
        %Plug.Parsers.RequestTooLargeError{} -> {413, "too large"}
        _ -> {conn.status, "internal error"}
      end

    json(conn, status, %{"error" => msg})
  end
end
