defmodule Scry2Web.ColorMatchupsLiveTest do
  use Scry2Web.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias Scry2.{Matches, Settings, TestFactory}

  test "Matches shows mana symbols and updates color rows with format filters", %{conn: conn} do
    player = TestFactory.create_player()
    Settings.put!("active_player_id", player.id)
    TestFactory.create_card(arena_id: 93001, color_identity: "UW")

    TestFactory.create_match(
      mtga_match_id: "color-live",
      player_id: player.id,
      format: "Standard",
      won: true
    )

    Matches.record_revealed_card!(%{
      mtga_match_id: "color-live",
      seat_id: 2,
      is_local: false,
      arena_id: 93001,
      current_zone: "battlefield",
      turn_number: 1
    })

    {:ok, view, _} = live(conn, "/matches")
    assert has_element?(view, "#matches-color-matchups [data-colors=WU] .ms-w")
    assert has_element?(view, "#matches-color-matchups [data-colors=WU] .ms-u")
    assert has_element?(view, "#matches-color-matchups", "Observed colors")
    {:ok, brawl, _} = live(conn, "/matches?format=Brawl")
    refute has_element?(brawl, "#matches-color-matchups")
  end

  test "non-Brawl deck overview explains missing data; Brawl retains commander section", %{
    conn: conn
  } do
    for {format, id} <- [{"Standard", "colors-live-standard"}, {"Brawl", "colors-live-brawl"}] do
      deck = TestFactory.create_deck(mtga_deck_id: id, format: format)
      TestFactory.create_deck_match_result(deck: deck, mtga_match_id: id, won: true)
      {:ok, view, _} = live(conn, "/decks/#{id}")

      if format == "Brawl" do
        assert has_element?(view, "#deck-commander-matchups")
        refute has_element?(view, "#deck-color-matchups")
      else
        assert has_element?(view, "#deck-color-matchups", "No opponent colors known yet")
        refute has_element?(view, "#deck-commander-matchups")
      end
    end
  end

  test "deck overview renders the observed matchup record with mana symbols", %{conn: conn} do
    deck = TestFactory.create_deck(mtga_deck_id: "colored-overview", format: "Timeless")
    TestFactory.create_card(arena_id: 95001, color_identity: "B")

    for {id, won} <- [{"colored-win", true}, {"colored-loss", false}] do
      TestFactory.create_deck_match_result(deck: deck, mtga_match_id: id, won: won)

      Matches.record_revealed_card!(%{
        mtga_match_id: id,
        seat_id: 2,
        is_local: false,
        arena_id: 95001,
        current_zone: "battlefield",
        turn_number: 1
      })
    end

    {:ok, view, _} = live(conn, "/decks/#{deck.mtga_deck_id}")
    assert has_element?(view, "#deck-color-matchups [data-colors=B] .ms-b")
    assert has_element?(view, "#deck-color-matchups [data-colors=B]", "1W\u20131L")
    assert has_element?(view, "#deck-color-matchups", "2 of 2 matches")
  end
end
