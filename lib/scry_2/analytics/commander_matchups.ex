defmodule Scry2.Analytics.CommanderMatchups do
  @moduledoc """
  Win rate grouped by the opponent's commander — the Brawl matchup table.

  Pure. Callers supply the completed match results, the opponent's
  commander grpIds per match (`Scry2.Matches.opponent_commanders_by_match_id/1`)
  and the card names for those grpIds (`Scry2.Cards.names_by_arena_ids/1`).
  Both the Matches page and a deck's page build their table through here,
  so the two can never disagree on what a matchup is.

  ## What a matchup is

  A matchup is keyed by commander **name**, not grpId. MTGA gives every
  printing of a card (alternate art, Alchemy rebalance, re-release) its
  own grpId, and a player who faced "Teferi, Time Raveler" cares about the
  card, not which printing the opponent owned.

  A partner pair is one matchup: the names are sorted and joined with
  `" + "`, so the pair reads the same whichever seat MTGA listed first.

  A grpId with no known name keeps a group of its own, labelled by id,
  rather than being dropped — the match was still played.

  ## Coverage

  The commander is known only for commander-format matches whose opening
  game state is still in the retained log, or that the memory reader saw.
  Results without one are not matchups, but they are counted in
  `:completed`, so a surface can say how much of the record the table
  covers.
  """

  alias Scry2.Analytics.WinRate

  @typedoc "One completed (or in-flight, ignored) match from the caller's read model."
  @type result :: %{
          required(:mtga_match_id) => String.t(),
          required(:won) => boolean() | nil,
          optional(:started_at) => DateTime.t() | nil,
          optional(atom()) => any()
        }

  @typedoc "Win rate against one commander (or partner pair)."
  @type matchup :: %{
          commander: String.t(),
          arena_ids: [integer()],
          total: pos_integer(),
          wins: non_neg_integer(),
          losses: non_neg_integer(),
          win_rate: float(),
          last_played_at: DateTime.t() | nil
        }

  @typedoc """
  The matchup table plus its coverage:

    * `:matchups` — most-played first, then by name
    * `:attributed` — completed matches with a known commander (the sum of
      every matchup's `:total`)
    * `:completed` — completed matches considered, commander known or not
  """
  @type summary :: %{
          matchups: [matchup()],
          attributed: non_neg_integer(),
          completed: non_neg_integer()
        }

  @doc """
  Builds the matchup table for `results`.

  Results whose `:won` is not a boolean (match still in progress, or its
  outcome never recorded) are ignored entirely. A match listed more than
  once counts once.

  ## Examples

      iex> results = [
      ...>   %{mtga_match_id: "m1", won: true},
      ...>   %{mtga_match_id: "m2", won: false},
      ...>   %{mtga_match_id: "m3", won: true}
      ...> ]
      iex> summary =
      ...>   Scry2.Analytics.CommanderMatchups.aggregate(
      ...>     results,
      ...>     %{"m1" => [100], "m2" => [101]},
      ...>     %{100 => "Teferi, Time Raveler", 101 => "Teferi, Time Raveler"}
      ...>   )
      iex> {summary.attributed, summary.completed}
      {2, 3}
      iex> [teferi] = summary.matchups
      iex> {teferi.commander, teferi.arena_ids, teferi.total, teferi.wins, teferi.win_rate}
      {"Teferi, Time Raveler", [100, 101], 2, 1, 50.0}
  """
  @spec aggregate(
          [result()],
          %{optional(String.t()) => [integer()]},
          %{optional(integer()) => String.t() | nil}
        ) :: summary()
  def aggregate(results, commanders_by_match, names_by_arena_id)
      when is_list(results) and is_map(commanders_by_match) and is_map(names_by_arena_id) do
    completed =
      results
      |> Enum.filter(&is_boolean(&1.won))
      |> Enum.uniq_by(& &1.mtga_match_id)

    attributed =
      Enum.flat_map(completed, fn result ->
        case Map.get(commanders_by_match, result.mtga_match_id, []) do
          [] -> []
          grp_ids -> [{label(grp_ids, names_by_arena_id), grp_ids, result}]
        end
      end)

    matchups =
      attributed
      |> Enum.group_by(fn {commander, _grp_ids, _result} -> commander end)
      |> Enum.map(fn {commander, entries} -> build_matchup(commander, entries) end)
      |> Enum.sort_by(&{-&1.total, &1.commander})

    %{matchups: matchups, attributed: length(attributed), completed: length(completed)}
  end

  @doc """
  Every grpId referenced in `commanders_by_match` — the ids whose names the
  caller must resolve before calling `aggregate/3`.
  """
  @spec arena_ids(%{optional(String.t()) => [integer()]}) :: [integer()]
  def arena_ids(commanders_by_match) when is_map(commanders_by_match) do
    commanders_by_match
    |> Map.values()
    |> List.flatten()
    |> Enum.uniq()
  end

  defp build_matchup(commander, entries) do
    total = length(entries)
    wins = Enum.count(entries, fn {_commander, _grp_ids, result} -> result.won end)

    %{
      commander: commander,
      arena_ids:
        entries
        |> Enum.flat_map(fn {_commander, grp_ids, _result} -> grp_ids end)
        |> Enum.uniq()
        |> Enum.sort(),
      total: total,
      wins: wins,
      losses: total - wins,
      win_rate: WinRate.percent(wins, total),
      last_played_at: last_played_at(entries)
    }
  end

  defp last_played_at(entries) do
    entries
    |> Enum.map(fn {_commander, _grp_ids, result} -> Map.get(result, :started_at) end)
    |> Enum.reject(&is_nil/1)
    |> Enum.max(DateTime, fn -> nil end)
  end

  defp label(grp_ids, names_by_arena_id) do
    grp_ids
    |> Enum.map(&name(&1, names_by_arena_id))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.join(" + ")
  end

  defp name(grp_id, names_by_arena_id) do
    case Map.get(names_by_arena_id, grp_id) do
      name when is_binary(name) and name != "" -> name
      _unknown -> "Unknown commander ##{grp_id}"
    end
  end
end
