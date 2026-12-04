defmodule Scry2.Matches.CommanderProjection do
  @moduledoc """
  Projects `commander_revealed` domain events into `matches_commanders` —
  the read model behind the win rate per opponent commander.

  ## Why the log, not memory

  The opening full game state of a commander game lists every seat's
  commander in the Command zone, owner included (see
  `Scry2.Events.Match.CommanderRevealed`). That works on every platform and
  for every match whose raw events are retained, unlike the memory
  reader's end-of-match snapshot (`Scry2.LiveState`), which is Linux-only
  and absent when reading is off. `Scry2.Matches.opponent_commanders_by_match_id/1`
  prefers this projection and falls back to the snapshot.

  ## Shape

  One row per `(match, seat, arena_id)`. Re-sighting a commander (a second
  game of the match, a repeated opening state) is a no-op.
  """
  use Scry2.Events.Projector,
    claimed_slugs: ~w(commander_revealed),
    projection_tables: [Scry2.Matches.Commander]

  alias Scry2.Events.Match.CommanderRevealed
  alias Scry2.Matches

  defp project(
         %CommanderRevealed{
           mtga_match_id: match_id,
           owner_seat_id: seat_id,
           card_arena_id: arena_id
         } = event
       )
       when is_binary(match_id) and is_integer(seat_id) and is_integer(arena_id) do
    Matches.record_commander!(%{
      mtga_match_id: match_id,
      seat_id: seat_id,
      is_local: event.owner_is_local,
      arena_id: arena_id
    })

    :ok
  end

  defp project(_event), do: :ok
end
