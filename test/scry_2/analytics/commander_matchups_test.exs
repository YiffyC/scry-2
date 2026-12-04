defmodule Scry2.Analytics.CommanderMatchupsTest do
  use ExUnit.Case, async: true

  alias Scry2.Analytics.CommanderMatchups

  doctest CommanderMatchups

  @teferi 70_001
  @teferi_alt_art 70_002
  @kenrith 70_003
  @pir 70_004
  @toothy 70_005

  @names %{
    @teferi => "Teferi, Time Raveler",
    @teferi_alt_art => "Teferi, Time Raveler",
    @kenrith => "Kenrith, the Returned King",
    @pir => "Pir, Imaginative Rascal",
    @toothy => "Toothy, Imaginary Friend"
  }

  defp result(id, won, started_at \\ nil),
    do: %{mtga_match_id: id, won: won, started_at: started_at}

  describe "aggregate/3" do
    test "empty input → empty table, zero coverage" do
      assert CommanderMatchups.aggregate([], %{}, %{}) ==
               %{matchups: [], attributed: 0, completed: 0}
    end

    test "computes record and win rate per commander" do
      results = [result("m1", true), result("m2", true), result("m3", false)]
      commanders = %{"m1" => [@teferi], "m2" => [@teferi], "m3" => [@teferi]}

      %{matchups: [teferi]} = CommanderMatchups.aggregate(results, commanders, @names)

      assert teferi.commander == "Teferi, Time Raveler"
      assert teferi.total == 3
      assert teferi.wins == 2
      assert teferi.losses == 1
      assert teferi.win_rate == 66.7
    end

    test "merges printings of the same card into one matchup" do
      results = [result("m1", true), result("m2", false)]
      commanders = %{"m1" => [@teferi], "m2" => [@teferi_alt_art]}

      %{matchups: [teferi]} = CommanderMatchups.aggregate(results, commanders, @names)

      assert teferi.total == 2
      assert teferi.arena_ids == [@teferi, @teferi_alt_art]
    end

    test "a partner pair is one matchup whatever the listing order" do
      results = [result("m1", true), result("m2", true)]
      commanders = %{"m1" => [@toothy, @pir], "m2" => [@pir, @toothy]}

      %{matchups: [pair]} = CommanderMatchups.aggregate(results, commanders, @names)

      assert pair.commander == "Pir, Imaginative Rascal + Toothy, Imaginary Friend"
      assert pair.total == 2
    end

    test "a partner pair is distinct from either partner alone" do
      results = [result("m1", true), result("m2", false)]
      commanders = %{"m1" => [@pir, @toothy], "m2" => [@pir]}

      %{matchups: matchups} = CommanderMatchups.aggregate(results, commanders, @names)

      assert Enum.map(matchups, & &1.commander) == [
               "Pir, Imaginative Rascal",
               "Pir, Imaginative Rascal + Toothy, Imaginary Friend"
             ]
    end

    test "orders most-faced first, then by name" do
      results = [result("m1", true), result("m2", true), result("m3", true), result("m4", false)]

      commanders = %{
        "m1" => [@teferi],
        "m2" => [@kenrith],
        "m3" => [@kenrith],
        "m4" => [@pir]
      }

      %{matchups: matchups} = CommanderMatchups.aggregate(results, commanders, @names)

      assert Enum.map(matchups, & &1.commander) == [
               "Kenrith, the Returned King",
               "Pir, Imaginative Rascal",
               "Teferi, Time Raveler"
             ]
    end

    test "matches without a known commander count toward completed only" do
      results = [result("m1", true), result("m2", false), result("m3", true)]
      commanders = %{"m1" => [@teferi]}

      summary = CommanderMatchups.aggregate(results, commanders, @names)

      assert summary.attributed == 1
      assert summary.completed == 3
      assert [%{total: 1}] = summary.matchups
    end

    test "an empty commander list is treated as unknown" do
      summary = CommanderMatchups.aggregate([result("m1", true)], %{"m1" => []}, @names)

      assert summary == %{matchups: [], attributed: 0, completed: 1}
    end

    test "ignores results with no recorded outcome" do
      results = [result("m1", true), result("m2", nil)]
      commanders = %{"m1" => [@teferi], "m2" => [@teferi]}

      summary = CommanderMatchups.aggregate(results, commanders, @names)

      assert summary.completed == 1
      assert [%{total: 1, wins: 1}] = summary.matchups
    end

    test "a match listed twice counts once" do
      results = [result("m1", false), result("m1", false)]

      summary = CommanderMatchups.aggregate(results, %{"m1" => [@teferi]}, @names)

      assert summary.completed == 1
      assert [%{total: 1, losses: 1}] = summary.matchups
    end

    test "a commander with no known name keeps its own labelled group" do
      summary = CommanderMatchups.aggregate([result("m1", true)], %{"m1" => [99_999]}, %{})

      assert [%{commander: "Unknown commander #99999", arena_ids: [99_999]}] = summary.matchups
    end

    test "a blank name is treated as unknown" do
      summary =
        CommanderMatchups.aggregate([result("m1", true)], %{"m1" => [99_999]}, %{99_999 => ""})

      assert [%{commander: "Unknown commander #99999"}] = summary.matchups
    end

    test "last_played_at is the latest start across the matchup" do
      results = [
        result("m1", true, ~U[2026-11-01 10:00:00Z]),
        result("m2", false, ~U[2026-11-20 10:00:00Z]),
        result("m3", true, nil)
      ]

      commanders = %{"m1" => [@teferi], "m2" => [@teferi], "m3" => [@teferi]}

      %{matchups: [teferi]} = CommanderMatchups.aggregate(results, commanders, @names)

      assert teferi.last_played_at == ~U[2026-11-20 10:00:00Z]
    end

    test "last_played_at is nil when no result carries a start time" do
      %{matchups: [teferi]} =
        CommanderMatchups.aggregate([result("m1", true)], %{"m1" => [@teferi]}, @names)

      assert teferi.last_played_at == nil
    end
  end

  describe "arena_ids/1" do
    test "lists every referenced grpId once" do
      commanders = %{"m1" => [@pir, @toothy], "m2" => [@pir], "m3" => [@teferi]}

      assert Enum.sort(CommanderMatchups.arena_ids(commanders)) == [@teferi, @pir, @toothy]
    end

    test "empty map → empty list" do
      assert CommanderMatchups.arena_ids(%{}) == []
    end
  end
end
