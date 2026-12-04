defmodule Scry2.ColorMatchupsTest do
  use Scry2.DataCase
  alias Scry2.{Matches, Decks, TestFactory}

  defp reveal(id, arena_id, local \\ false) do
    Matches.record_revealed_card!(%{
      mtga_match_id: id,
      arena_id: arena_id,
      seat_id: if(local, do: 1, else: 2),
      is_local: local,
      current_zone: "battlefield",
      turn_number: 1
    })
  end

  test "uses only opponent cards with canonical metadata, excludes Brawl, and respects filters" do
    player = TestFactory.create_player()
    other_player = TestFactory.create_player()
    TestFactory.create_card(arena_id: 91001, color_identity: "U")
    TestFactory.create_card(arena_id: 91002, color_identity: "W")
    TestFactory.create_card(arena_id: 91003, color_identity: "B")
    TestFactory.create_card(arena_id: 91004, color_identity: "")

    for {id, format, won, games} <- [
          {"standard", "Standard", true, 1},
          {"bo3", "Standard", false, 3},
          {"draft", "Draft", false, 1},
          {"brawl", "Brawl", true, 1},
          {"sbrawl", "StandardBrawl", true, 1},
          {"unknown", "Standard", true, 1},
          {"colorless", "Standard", false, 1}
        ] do
      TestFactory.create_match(
        mtga_match_id: id,
        format: format,
        won: won,
        num_games: games,
        format_type: if(games == 3, do: "Traditional", else: "Constructed"),
        player_id: player.id
      )

      reveal(
        id,
        if(id == "unknown", do: 99_999_998, else: if(id == "colorless", do: 91004, else: 91001))
      )
    end

    reveal("standard", 91002)
    reveal("standard", 91003, true)
    reveal("standard", 99_999_997)
    summary = Matches.opponent_color_matchups(player_id: player.id, format: "Standard", bo: "1")
    assert summary.completed == 3
    assert summary.attributed == 2
    assert Enum.sort(Enum.map(summary.matchups, & &1.colors)) == ["", "WU"]
    assert Matches.opponent_color_matchups(format: "Brawl").completed == 0
    assert Matches.opponent_color_matchups(format: "StandardBrawl").completed == 0
    assert Matches.opponent_color_matchups(player_id: other_player.id).completed == 0
    assert Matches.opponent_color_matchups(player_id: player.id, won: true).attributed == 1
    assert Matches.opponent_color_matchups(player_id: player.id).completed == 5
  end

  test "deck results use observed colors without requiring a match projection row" do
    TestFactory.create_card(arena_id: 92001, color_identity: "B")
    deck = TestFactory.create_deck(mtga_deck_id: "colors-deck", format: "Standard")

    other =
      TestFactory.create_deck(
        mtga_deck_id: "colors-other",
        current_main_deck: %{"cards" => [%{"arena_id" => 123, "count" => 4}]}
      )

    TestFactory.create_deck_match_result(deck: deck, mtga_match_id: "colors-win", won: true)
    TestFactory.create_deck_match_result(deck: deck, mtga_match_id: "colors-loss", won: false)

    TestFactory.create_deck_match_result(
      deck: other,
      mtga_match_id: "colors-other-match",
      won: false
    )

    reveal("colors-win", 92001)
    reveal("colors-loss", 92001)
    reveal("colors-other-match", 92001)

    assert %{completed: 2, attributed: 2, matchups: [%{colors: "B", wins: 1, losses: 1}]} =
             Decks.opponent_color_matchups(deck.mtga_deck_id)
  end

  test "combines results for equivalent decklists across printings" do
    TestFactory.create_card(arena_id: 94001, name: "Island", color_identity: "U")
    TestFactory.create_card(arena_id: 94002, name: "Island", color_identity: "U")

    for {id, arena_id, won} <- [{"color-group-a", 94001, true}, {"color-group-b", 94002, false}] do
      deck =
        TestFactory.create_deck(
          mtga_deck_id: id,
          current_main_deck: %{"cards" => [%{"arena_id" => arena_id, "count" => 60}]}
        )

      TestFactory.create_deck_match_result(deck: deck, mtga_match_id: id, won: won)
      reveal(id, arena_id)
    end

    assert %{completed: 2, matchups: [%{colors: "U", total: 2, wins: 1}]} =
             Decks.opponent_color_matchups("color-group-a")
  end
end
