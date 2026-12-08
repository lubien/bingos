defmodule Bingos.Repo.Migrations.CreateBingoRooms do
  use Ecto.Migration

  # create_if_not_exists: production already has this table from the first (Python) version
  def change do
    create_if_not_exists table(:bingo_rooms, primary_key: false) do
      add :code, :text, primary_key: true
      add :data, :map, null: false
      add :created_at, :timestamptz, null: false, default: fragment("now()")
      add :updated_at, :timestamptz, null: false, default: fragment("now()")
    end
  end
end
