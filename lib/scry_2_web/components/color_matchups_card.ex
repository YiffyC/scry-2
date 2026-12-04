defmodule Scry2Web.Components.ColorMatchupsCard do
  @moduledoc "Win rates by observed opponent color identity, with explicit partial coverage."
  use Phoenix.Component
  import Scry2Web.CoreComponents, only: [mana_pips: 1, sample_pill: 1]

  import Scry2Web.LiveHelpers,
    only: [format_win_rate: 1, record_str: 2, win_rate_bar_class: 1, win_rate_class: 1]

  alias Scry2Web.Components.CommanderMatchupsCard

  attr :id, :string, required: true
  attr :summary, :map, required: true
  attr :class, :string, default: nil

  def card(assigns) do
    {head, tail} = CommanderMatchupsCard.split_visible(assigns.summary.matchups, 8)
    assigns = assign(assigns, head: head, tail: tail)

    ~H"""
    <section :if={@summary.completed > 0} id={@id} class={["bg-base-200 rounded-xl p-5", @class]}>
      <div class="flex items-center justify-between gap-3">
        <h3 class="text-xs font-semibold text-base-content/40 uppercase tracking-widest">
          Vs opponent colors
        </h3>
        <.sample_pill :if={@summary.attributed > 0}>n={@summary.attributed}</.sample_pill>
      </div>
      <p class="text-xs text-base-content/50 mt-2">
        Observed colors from revealed cards; unseen colors may be missing, and generated cards
        may add colors. This is an estimate, not the full deck identity.
      </p>
      <p class="text-xs text-base-content/50 mt-1">
        Opponent colors observed for {@summary.attributed} of {@summary.completed} matches.
      </p>
      <p :if={@summary.attributed == 0} class="text-sm text-base-content/50 mt-2">
        No opponent colors known yet. This fills in as cards are revealed and their metadata is available.
      </p>
      <div :if={@head != []} class="flex flex-col gap-2.5 mt-4">
        <.row :for={matchup <- @head} matchup={matchup} />
      </div>
      <details :if={@tail != []} class="group mt-2.5">
        <summary class="cursor-pointer text-xs text-base-content/50">
          <span class="group-open:hidden">Show all colors (+{length(@tail)})</span>
          <span class="hidden group-open:inline">Show fewer</span>
        </summary>
        <div class="flex flex-col gap-2.5 mt-2.5">
          <.row :for={matchup <- @tail} matchup={matchup} />
        </div>
      </details>
      <p
        :if={Enum.any?(@summary.matchups, &CommanderMatchupsCard.low_sample?/1)}
        class="text-xs text-base-content/40 mt-3"
      >
        Colors faced fewer than {CommanderMatchupsCard.low_sample_threshold()} times are dimmed.
      </p>
    </section>
    """
  end

  attr :matchup, :map, required: true

  defp row(assigns) do
    ~H"""
    <div
      data-colors={if(@matchup.colors == "", do: "C", else: @matchup.colors)}
      class={["text-sm", CommanderMatchupsCard.low_sample?(@matchup) && "opacity-40"]}
    >
      <div class="flex justify-between gap-3 mb-1">
        <span class="flex items-center gap-2 text-base-content/80">
          <.mana_pips colors={@matchup.colors} />
          <span>{if(@matchup.colors == "", do: "C", else: @matchup.colors)}</span>
        </span>
        <span class={["tabular-nums shrink-0", win_rate_class(@matchup.win_rate)]}>
          {format_win_rate(@matchup.win_rate)} ? {record_str(@matchup.wins, @matchup.losses)}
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
end
