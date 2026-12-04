defmodule Scry2.Events.Match.CommanderRevealed do
  @moduledoc """
  A player's commander was in the Command zone when a game started — the
  identity of each seat's commander in a commander format (Brawl).

  Event type: :state_change

  ## Source

  Produced by `Scry2.Events.IdentifyDomainEvents` from the full game state
  MTGA sends at game start: a `GREMessageType_GameStateMessage` whose
  `gameStateMessage.type` is `"GameStateType_Full"` and whose
  `gameInfo.stage` is `"GameStage_Start"`. One event per card object that
  state lists in a `ZoneType_Command` zone.

  The Command zone is public and shared (it carries no `ownerSeatId`), but
  each card object in it carries its own `ownerSeatId` — so the log names
  the **opponent's** commander from the first game state, whether or not it
  is ever cast. Observed on real Brawl logs (2026-12): exactly one card
  object per seat, both seats in the same opening state; a partner pair
  would be two objects under one seat (`deckConstraintInfo.maxCommanderSize`
  is 2).

  Commanders that return to the Command zone later in the game arrive in
  diff states and are not re-reported. Emblems (`GameObjectType_Emblem`)
  are not card objects and are never reported.

  ## Fields

  - `player_id` — MTGA player identifier
  - `mtga_match_id` — match the game belongs to
  - `game_number` — game within the match
  - `owner_seat_id` — GRE seat that owns the commander
  - `owner_is_local` — whether `owner_seat_id` is the local player's seat,
    resolved against the batch's `player_seat`. GRE seat ids are per-match
    numbers and the local player alternates seats, so consumers need this
    role rather than the raw number.
  - `card_arena_id` — arena_id (grpId) of the commander card

  ## Slug

  `"commander_revealed"` — stable, do not rename.
  """

  @enforce_keys [:mtga_match_id, :owner_seat_id, :card_arena_id, :occurred_at]
  @behaviour Scry2.Events.DomainEvent

  alias Scry2.Events.Payload

  defstruct [
    :player_id,
    :mtga_match_id,
    :game_number,
    :owner_seat_id,
    :owner_is_local,
    :card_arena_id,
    :occurred_at
  ]

  @type t :: %__MODULE__{
          player_id: integer() | nil,
          mtga_match_id: String.t(),
          game_number: integer() | nil,
          owner_seat_id: integer(),
          owner_is_local: boolean() | nil,
          card_arena_id: integer(),
          occurred_at: DateTime.t()
        }

  def from_payload(payload) do
    %__MODULE__{
      player_id: payload["player_id"],
      mtga_match_id: payload["mtga_match_id"],
      game_number: payload["game_number"],
      owner_seat_id: payload["owner_seat_id"],
      owner_is_local: payload["owner_is_local"],
      card_arena_id: payload["card_arena_id"],
      occurred_at: Payload.parse_datetime(payload["occurred_at"])
    }
  end

  defimpl Scry2.Events.Event do
    def type_slug(_), do: "commander_revealed"
    def mtga_timestamp(%{occurred_at: ts}), do: ts
  end
end
