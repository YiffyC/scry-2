defmodule Scry2.Analytics.ColorMatchups do
  @moduledoc """
  Win rates by observed opponent color identity. Colors are an
  estimate from revealed cards (including any generated cards), not the opponent's hidden decklist.
  Unknown card metadata never implies colorless.
  """
  alias Scry2.Analytics.WinRate

  @colors ~w(W U B R G)

  def aggregate(results, colors_by_match) do
    completed = results |> Enum.filter(&is_boolean(&1.won)) |> Enum.uniq_by(& &1.mtga_match_id)
    attributed = Enum.filter(completed, &Map.has_key?(colors_by_match, &1.mtga_match_id))

    matchups =
      attributed
      |> Enum.group_by(&Map.fetch!(colors_by_match, &1.mtga_match_id))
      |> Enum.map(fn {colors, entries} ->
        total = length(entries)
        wins = Enum.count(entries, & &1.won)

        last_played_at =
          entries
          |> Enum.map(&Map.get(&1, :started_at))
          |> Enum.reject(&is_nil/1)
          |> Enum.max(DateTime, fn -> nil end)

        %{
          colors: colors,
          total: total,
          wins: wins,
          losses: total - wins,
          win_rate: WinRate.percent(wins, total),
          last_played_at: last_played_at
        }
      end)
      |> Enum.sort_by(&{-&1.total, &1.colors})

    %{matchups: matchups, attributed: length(attributed), completed: length(completed)}
  end

  @doc "Canonical WUBRG union; nil means no reliable card metadata was observed."
  def identity(identities) do
    known = Enum.filter(identities, &is_binary/1)

    if known == [] do
      nil
    else
      @colors
      |> Enum.filter(fn color -> Enum.any?(known, &String.contains?(&1, color)) end)
      |> Enum.join()
    end
  end
end
