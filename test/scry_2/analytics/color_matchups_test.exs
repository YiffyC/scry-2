defmodule Scry2.Analytics.ColorMatchupsTest do
  use ExUnit.Case, async: true
  alias Scry2.Analytics.ColorMatchups

  test "unions identities in WUBRG order and distinguishes missing from colorless metadata" do
    assert ColorMatchups.identity(["UW", "B", "WU", nil]) == "WUB"
    assert ColorMatchups.identity([""]) == ""
    assert ColorMatchups.identity([nil]) == nil
    assert ColorMatchups.identity([]) == nil
  end

  test "groups observed colors, ignores unfinished matches and deduplicates results" do
    results = [
      %{mtga_match_id: "a", won: true},
      %{mtga_match_id: "a", won: true},
      %{mtga_match_id: "b", won: false},
      %{mtga_match_id: "c", won: true},
      %{mtga_match_id: "unknown", won: false},
      %{mtga_match_id: "unfinished", won: nil}
    ]

    summary =
      ColorMatchups.aggregate(results, %{"a" => "WU", "b" => "WU", "c" => "", "unfinished" => "B"})

    assert summary.completed == 4
    assert summary.attributed == 3

    assert [
             %{colors: "WU", total: 2, wins: 1, losses: 1, win_rate: 50.0},
             %{colors: "", total: 1}
           ] = summary.matchups
  end
end
