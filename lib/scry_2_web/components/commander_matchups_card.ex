defmodule Scry2Web.Components.CommanderMatchupsCard do
  @moduledoc """
  Renders the "vs opponent commander" win-rate table — one row per
  commander (or partner pair) faced in Brawl, most-faced first.

  Fed by `t:Scry2.Analytics.CommanderMatchups.summary/0`, from either
  `Scry2.Matches.opponent_commander_matchups/1` (Matches page) or
  `Scry2.Decks.opponent_commander_matchups/1` (a deck's Overview tab).

  Hidden when no match in scope has a known commander — except on a Brawl
  deck's page (`show_coverage`), where an empty table would read as a bug,
  so it says why instead. The first
  `visible_count` rows show; the rest fold into a native `<details>`
  disclosure, so the table needs no LiveView state. Rows below the
  low-sample threshold are dimmed — a 2–1 record is a rumour, not a
  matchup.

  The helpers that carry logic are public and unit-tested per ADR-013;
  the rest is template wiring.
  """

  use Phoenix.Component

  import Scry2Web.CoreComponents, only: [sample_pill: 1]

  import Scry2Web.LiveHelpers,
    only: [format_win_rate: 1, record_str: 2, win_rate_bar_class: 1, win_rate_class: 1]

  alias Scry2.Analytics.CommanderMatchups

  # Same threshold as the deck page's per-card metrics
  # (`Scry2Web.DecksAnalysisHelpers.low_sample?/1`).
  @low_sample_threshold 5

  attr :id, :string, required: true
  attr :summary, :map, required: true, doc: "`t:Scry2.Analytics.CommanderMatchups.summary/0`."

  attr :show_coverage, :boolean,
    default: false,
    doc: """
    Say how many of the scope's matches have a known commander, and explain
    an empty table. Meaningful only when every match in scope is a Brawl
    match (a Brawl deck's page); on the Matches page the scope mixes formats
    and the ratio would mislead.
    """

  attr :visible_count, :integer, default: 8
  attr :class, :string, default: nil

  def card(assigns) do
    {head, tail} = split_visible(assigns.summary.matchups, assigns.visible_count)

    assigns =
      assign(assigns,
        display: display(assigns.summary, assigns.show_coverage),
        head: head,
        tail: tail,
        coverage_note: if(assigns.show_coverage, do: coverage_note(assigns.summary)),
        any_low_sample?: Enum.any?(assigns.summary.matchups, &low_sample?/1)
      )

    ~H"""
    <section :if={@display != :hidden} id={@id} class={["bg-base-200 rounded-xl p-5", @class]}>
      <div class="flex items-center justify-between gap-3">
        <h3 class="text-xs font-semibold text-base-content/40 uppercase tracking-widest">
          Vs opponent commander
        </h3>
        <.sample_pill :if={@display == :table}>n={@summary.attributed}</.sample_pill>
      </div>

      <p :if={@display == :no_commanders} class="text-sm text-base-content/50 mt-2">
        No opponent commander known for this deck's matches yet. Commanders
        are read from the game log at the start of each game, so this fills
        in as you play.
      </p>

      <p :if={@coverage_note} class="text-xs text-base-content/50 mt-1">{@coverage_note}</p>

      <div :if={@head != []} class="flex flex-col gap-2.5 mt-4">
        <.matchup_row :for={matchup <- @head} matchup={matchup} />
      </div>

      <details :if={@tail != []} class="group mt-2.5">
        <summary class="list-none [&::-webkit-details-marker]:hidden cursor-pointer text-xs text-base-content/50 hover:text-base-content transition-colors">
          <span class="group-open:hidden">Show all commanders (+{length(@tail)})</span>
          <span class="hidden group-open:inline">Show fewer</span>
        </summary>
        <div class="flex flex-col gap-2.5 mt-2.5">
          <.matchup_row :for={matchup <- @tail} matchup={matchup} />
        </div>
      </details>

      <p :if={@any_low_sample?} class="text-xs text-base-content/40 mt-3">
        Commanders faced fewer than {low_sample_threshold()} times are dimmed.
      </p>
    </section>
    """
  end

  attr :matchup, :map, required: true

  defp matchup_row(assigns) do
    ~H"""
    <div class={["text-sm", low_sample?(@matchup) && "opacity-40"]}>
      <div class="flex justify-between gap-3 mb-1">
        <span class="text-base-content/80 truncate" title={@matchup.commander}>
          {@matchup.commander}
        </span>
        <span class={["tabular-nums shrink-0", win_rate_class(@matchup.win_rate)]}>
          {format_win_rate(@matchup.win_rate)} · {record_str(@matchup.wins, @matchup.losses)}
        </span>
      </div>
      <div class="w-full bg-base-300 rounded-full h-1.5">
        <div
          class={["h-1.5 rounded-full", win_rate_bar_class(@matchup.win_rate)]}
          style={"width: #{@matchup.win_rate}%"}
        />
      </div>
    </div>
    """
  end

  # ── Logic (ADR-013) ──────────────────────────────────────────────────

  @doc """
  What the card shows: the matchup `:table`, a `:no_commanders`
  explanation (only where `show_coverage` says every match in scope is
  Brawl, and there are matches), or nothing (`:hidden`).

      iex> alias Scry2Web.Components.CommanderMatchupsCard, as: Card
      iex> Card.display(%{matchups: [%{total: 1}], completed: 1}, false)
      :table
      iex> Card.display(%{matchups: [], completed: 3}, true)
      :no_commanders
      iex> Card.display(%{matchups: [], completed: 3}, false)
      :hidden
      iex> Card.display(%{matchups: [], completed: 0}, true)
      :hidden
  """
  @spec display(%{matchups: list(), completed: non_neg_integer()}, boolean()) ::
          :table | :no_commanders | :hidden
  def display(%{matchups: [_ | _]}, _show_coverage), do: :table
  def display(%{completed: completed}, true) when completed > 0, do: :no_commanders
  def display(_summary, _show_coverage), do: :hidden

  @doc "The number of matches below which a matchup is shown as low-sample."
  @spec low_sample_threshold() :: pos_integer()
  def low_sample_threshold, do: @low_sample_threshold

  @doc """
  True when a matchup has too few matches to read anything into.

      iex> Scry2Web.Components.CommanderMatchupsCard.low_sample?(%{total: 4})
      true

      iex> Scry2Web.Components.CommanderMatchupsCard.low_sample?(%{total: 5})
      false
  """
  @spec low_sample?(%{total: non_neg_integer()}) :: boolean()
  def low_sample?(%{total: total}), do: total < @low_sample_threshold

  @doc """
  Splits matchups into the rows shown up front and the rows folded away.

      iex> Scry2Web.Components.CommanderMatchupsCard.split_visible([:a, :b, :c], 2)
      {[:a, :b], [:c]}

      iex> Scry2Web.Components.CommanderMatchupsCard.split_visible([:a], 2)
      {[:a], []}
  """
  @spec split_visible([CommanderMatchups.matchup()], non_neg_integer()) ::
          {[CommanderMatchups.matchup()], [CommanderMatchups.matchup()]}
  def split_visible(matchups, visible_count), do: Enum.split(matchups, visible_count)

  @doc """
  A one-line note when only part of the scope has a known commander, or
  `nil` when the table covers every completed match (or none of it — the
  `:no_commanders` state says that on its own).

      iex> Scry2Web.Components.CommanderMatchupsCard.coverage_note(%{attributed: 18, completed: 20})
      "Opponent commander known for 18 of 20 matches."

      iex> Scry2Web.Components.CommanderMatchupsCard.coverage_note(%{attributed: 20, completed: 20})
      nil

      iex> Scry2Web.Components.CommanderMatchupsCard.coverage_note(%{attributed: 0, completed: 20})
      nil
  """
  @spec coverage_note(%{attributed: non_neg_integer(), completed: non_neg_integer()}) ::
          String.t() | nil
  def coverage_note(%{attributed: attributed, completed: completed})
      when attributed > 0 and attributed < completed do
    "Opponent commander known for #{attributed} of #{completed} matches."
  end

  def coverage_note(_summary), do: nil
end
