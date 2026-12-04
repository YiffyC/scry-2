defmodule Scry2.Matches.CommanderProjectionTest do
  @moduledoc """
  The commander read model (`matches_commanders`) and the opponent
  commander lookup that prefers it over the memory reader's snapshot.
  """
  use Scry2.DataCase

  import Scry2.ProjectorCase

  alias Scry2.Events.Match.CommanderRevealed
  alias Scry2.LiveState
  alias Scry2.Matches
  alias Scry2.Matches.{Commander, CommanderProjection}

  @at ~U[2026-12-04 14:21:15Z]

  defp revealed(attrs) do
    struct!(
      CommanderRevealed,
      Map.merge(
        %{
          mtga_match_id: "brawl-1",
          game_number: 1,
          owner_seat_id: 1,
          owner_is_local: false,
          card_arena_id: 69_451,
          occurred_at: @at
        },
        Map.new(attrs)
      )
    )
  end

  describe "rebuild!/0" do
    test "records each seat's commander with its role" do
      project_events(CommanderProjection, [
        revealed(owner_seat_id: 1, owner_is_local: false, card_arena_id: 69_451),
        revealed(owner_seat_id: 2, owner_is_local: true, card_arena_id: 80_364)
      ])

      rows = Repo.all(from c in Commander, order_by: c.seat_id)

      assert [
               %Commander{seat_id: 1, is_local: false, arena_id: 69_451},
               %Commander{seat_id: 2, is_local: true, arena_id: 80_364}
             ] = rows
    end

    test "re-sighting a commander (later game, repeated opening state) is a no-op" do
      project_events(CommanderProjection, [
        revealed(game_number: 1),
        revealed(game_number: 1),
        revealed(game_number: 2)
      ])

      assert Repo.aggregate(Commander, :count) == 1
    end

    test "skips an event without a match id" do
      project_events(CommanderProjection, [revealed(mtga_match_id: nil)])

      assert Repo.aggregate(Commander, :count) == 0
    end
  end

  describe "opponent_commanders_by_match_id/1" do
    test "returns the opponent's commander, never the local player's" do
      project_events(CommanderProjection, [
        revealed(owner_seat_id: 1, owner_is_local: false, card_arena_id: 69_451),
        revealed(owner_seat_id: 2, owner_is_local: true, card_arena_id: 80_364)
      ])

      assert Matches.opponent_commanders_by_match_id(["brawl-1"]) == %{"brawl-1" => [69_451]}
    end

    test "a partner pair is both of the opponent's commanders, sorted" do
      project_events(CommanderProjection, [
        revealed(card_arena_id: 90_002),
        revealed(card_arena_id: 90_001)
      ])

      assert Matches.opponent_commanders_by_match_id(["brawl-1"]) ==
               %{"brawl-1" => [90_001, 90_002]}
    end

    test "falls back to the memory snapshot for matches the log does not cover" do
      project_events(CommanderProjection, [revealed(mtga_match_id: "from-log")])

      {:ok, _} =
        LiveState.record_final("from-memory", %{
          reader_version: "0.0.1",
          opponent_commander_grp_ids: [70_740]
        })

      assert Matches.opponent_commanders_by_match_id(["from-log", "from-memory", "unknown"]) ==
               %{"from-log" => [69_451], "from-memory" => [70_740]}
    end

    test "the log wins when both sources know the match" do
      project_events(CommanderProjection, [revealed(card_arena_id: 69_451)])

      {:ok, _} =
        LiveState.record_final("brawl-1", %{
          reader_version: "0.0.1",
          opponent_commander_grp_ids: [11_111]
        })

      assert Matches.opponent_commanders_by_match_id(["brawl-1"]) == %{"brawl-1" => [69_451]}
    end

    test "empty input → empty map" do
      assert Matches.opponent_commanders_by_match_id([]) == %{}
    end
  end
end
