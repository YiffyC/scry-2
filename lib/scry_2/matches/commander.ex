defmodule Scry2.Matches.Commander do
  @moduledoc """
  One seat's commander in one match (Brawl), as the opening game state
  showed it in the Command zone.

  Projection row — rebuildable from `domain_events` at any time via
  `Scry2.Matches.CommanderProjection.rebuild!/1`. Never written outside
  that projector. A partner pair is two rows under the same seat; the
  same commander seen again in a later game of the match collapses onto
  its existing row.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "matches_commanders" do
    field :mtga_match_id, :string
    field :seat_id, :integer
    field :is_local, :boolean
    field :arena_id, :integer

    timestamps(type: :utc_datetime_usec)
  end

  @cast_fields [:mtga_match_id, :seat_id, :is_local, :arena_id]
  @required [:mtga_match_id, :seat_id, :arena_id]

  @doc "Build a changeset for a commander projection row."
  @spec changeset(t() | %__MODULE__{}, map()) :: Ecto.Changeset.t()
  def changeset(commander, attrs) do
    commander
    |> cast(attrs, @cast_fields)
    |> validate_required(@required)
    |> unique_constraint([:mtga_match_id, :seat_id, :arena_id])
  end
end
