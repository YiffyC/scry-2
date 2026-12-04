defmodule Scry2Web.Components.CommanderMatchupsCardTest do
  use ExUnit.Case, async: true

  alias Scry2Web.Components.CommanderMatchupsCard, as: Card

  doctest Scry2Web.Components.CommanderMatchupsCard

  defp summary(matchups, attributed, completed),
    do: %{matchups: matchups, attributed: attributed, completed: completed}

  describe "display/2" do
    test "shows the table whenever there is at least one matchup" do
      assert Card.display(summary([%{total: 1}], 1, 9), false) == :table
      assert Card.display(summary([%{total: 1}], 1, 9), true) == :table
    end

    test "explains an empty table only where coverage is meaningful" do
      assert Card.display(summary([], 0, 4), true) == :no_commanders
      assert Card.display(summary([], 0, 4), false) == :hidden
    end

    test "stays hidden when there are no matches at all" do
      assert Card.display(summary([], 0, 0), true) == :hidden
    end
  end

  describe "coverage_note/1" do
    test "notes partial coverage" do
      assert Card.coverage_note(summary([], 3, 5)) =~ "3 of 5 matches"
    end

    test "is silent at full or zero coverage" do
      assert Card.coverage_note(summary([], 5, 5)) == nil
      assert Card.coverage_note(summary([], 0, 5)) == nil
    end
  end

  describe "low_sample?/1" do
    test "flags matchups below the threshold" do
      threshold = Card.low_sample_threshold()

      assert Card.low_sample?(%{total: threshold - 1})
      refute Card.low_sample?(%{total: threshold})
    end
  end

  describe "split_visible/2" do
    test "keeps order and splits at the visible count" do
      assert Card.split_visible([1, 2, 3, 4], 3) == {[1, 2, 3], [4]}
      assert Card.split_visible([], 3) == {[], []}
    end
  end
end
