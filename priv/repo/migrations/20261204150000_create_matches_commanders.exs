defmodule Scry2.Repo.Migrations.CreateMatchesCommanders do
  @moduledoc """
  `matches_commanders` — each seat's commander per match, projected from
  `commander_revealed` domain events (the Command zone of the opening game
  state). A projection: rebuildable from `domain_events` at any time, so
  creating it empty loses nothing — the reingest triggered by the new event
  type fills it from the retained raw log.
  """
  use Ecto.Migration

  def change do
    create table(:matches_commanders) do
      add :mtga_match_id, :string, null: false
      # GRE seat number (per match) and the resolved role: the local player
      # alternates seats, so `is_local` is what consumers filter on.
      add :seat_id, :integer, null: false
      add :is_local, :boolean
      add :arena_id, :integer, null: false

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:matches_commanders, [:mtga_match_id, :seat_id, :arena_id])
    create index(:matches_commanders, [:mtga_match_id, :is_local])
  end
end
