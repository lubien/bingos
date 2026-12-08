defmodule Bingos.Room do
  @moduledoc "A bingo room. All game state lives in the `data` jsonb document."
  use Ecto.Schema

  @primary_key {:code, :string, autogenerate: false}
  schema "bingo_rooms" do
    field :data, :map
    timestamps(inserted_at: :created_at, type: :utc_datetime_usec)
  end
end
