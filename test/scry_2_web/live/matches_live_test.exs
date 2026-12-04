defmodule Scry2Web.MatchesLiveTest do
  use Scry2Web.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Scry2.Settings
  alias Scry2.TestFactory, as: Factory

  setup do
    player = Factory.create_player()
    Settings.put!("active_player_id", player.id)
    %{player: player}
  end

  describe "match detail — revealed cards" do
    test "renders revealed cards and completes the image-caching async", %{conn: conn} do
      match = Factory.create_match(mtga_match_id: "revealed-images-1")

      {:ok, _snapshot} =
        Scry2.LiveState.record_final("revealed-images-1", %{reader_version: "0.0.1"})

      for arena_id <- [999_991, 999_992] do
        Scry2.Matches.record_revealed_card!(%{
          mtga_match_id: "revealed-images-1",
          seat_id: 2,
          arena_id: arena_id,
          current_zone: "battlefield"
        })
      end

      {:ok, view, html} = live(conn, ~p"/matches/#{match.id}")
      assert html =~ "Revealed cards"

      # Drains the :cache_images start_async kicked off on detail load —
      # fails if the LiveView lacks a matching handle_async clause.
      assert render_async(view) =~ "Revealed cards"
    end
  end

  describe "match index — commander matchups" do
    test "shows win rate against each recorded opponent commander", %{
      conn: conn,
      player: player
    } do
      Factory.create_card(arena_id: 82_001, name: "Teferi, Time Raveler")

      for {match_id, won} <- [{"cm-live-1", true}, {"cm-live-2", false}] do
        Factory.create_match(
          mtga_match_id: match_id,
          player_id: player.id,
          format: "Brawl",
          won: won
        )

        {:ok, _} =
          Scry2.LiveState.record_final(match_id, %{
            reader_version: "0.0.1",
            opponent_commander_grp_ids: [82_001]
          })
      end

      {:ok, _view, html} = live(conn, ~p"/matches")

      assert html =~ "Vs opponent commander"
      assert html =~ "Teferi, Time Raveler"
      assert html =~ "1W–1L"
    end

    test "is absent when no match has a recorded commander", %{conn: conn, player: player} do
      Factory.create_match(mtga_match_id: "no-cmd-1", player_id: player.id, won: true)

      {:ok, _view, html} = live(conn, ~p"/matches")

      refute html =~ "Vs opponent commander"
    end
  end

  describe "match detail — opponent + rank display" do
    test "renders memory-enriched opponent screen name and rank", %{conn: conn} do
      match =
        Factory.create_match(
          mtga_match_id: "rank-detail-1",
          opponent_screen_name: "RealOpponent#42",
          opponent_rank: "Diamond 2",
          player_rank: "Platinum 4"
        )

      {:ok, _view, html} = live(conn, ~p"/matches/#{match.id}")

      assert html =~ "RealOpponent#42"
      assert html =~ "Diamond 2"
      assert html =~ "Platinum 4"
    end

    test "renders Mythic placement when opponent has placement", %{conn: conn} do
      match =
        Factory.create_match(
          mtga_match_id: "rank-detail-2",
          opponent_screen_name: "TopPlayer",
          opponent_rank: "Mythic",
          opponent_rank_mythic_placement: 142
        )

      {:ok, _view, html} = live(conn, ~p"/matches/#{match.id}")

      assert html =~ "TopPlayer"
      assert html =~ "Mythic #142"
    end

    test "renders Mythic percentile when opponent has no placement", %{conn: conn} do
      match =
        Factory.create_match(
          mtga_match_id: "rank-detail-3",
          opponent_screen_name: "Climbing",
          opponent_rank: "Mythic",
          opponent_rank_mythic_percentile: 88
        )

      {:ok, _view, html} = live(conn, ~p"/matches/#{match.id}")

      assert html =~ "Climbing"
      assert html =~ "Mythic 88%"
    end
  end
end
