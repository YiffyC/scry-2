defmodule Scry2.Events.PipelineHash do
  @moduledoc """
  Compile-time AST hashing for the translation pipeline.

  Hashes the source AST of all modules that affect domain event
  translation: IdentifyDomainEvents and its per-message sub-translators
  (`identify_domain_events/`), EnrichEvents, SnapshotDiff,
  SnapshotConvert, IngestionState, and every domain event struct.

  A change to any of these modules produces a different hash,
  signaling that full reingestion is needed on startup. The hash
  is baked into the `.beam` file — zero file I/O at runtime.

  Whitespace and comments are stripped by `Code.string_to_quoted/1`,
  so formatting-only changes do not alter the hash.
  """

  # Translator-layer source files
  @translator_files [
    "lib/scry_2/events/identify_domain_events.ex",
    "lib/scry_2/events/enrich_events.ex",
    "lib/scry_2/events/snapshot_diff.ex",
    "lib/scry_2/events/snapshot_convert.ex",
    "lib/scry_2/events/ingestion_state.ex",
    "lib/scry_2/events/ingestion_state/session.ex",
    "lib/scry_2/events/ingestion_state/match.ex"
  ]

  # Directories hashed whole: the IdentifyDomainEvents sub-translators
  # (GameStateMessage, ConnectResp, … — the translator proper, so a change
  # there must trigger a reingest) and the domain event structs in each
  # category subdirectory.
  @event_struct_dirs ~w(match deck draft gameplay economy event progression session)
  @hashed_globs [
    "lib/scry_2/events/identify_domain_events/*.ex"
    | Enum.map(@event_struct_dirs, &"lib/scry_2/events/#{&1}/*.ex")
  ]

  @all_files Enum.sort(@translator_files ++ Enum.flat_map(@hashed_globs, &Path.wildcard/1))

  # Register each file as an external resource so Mix recompiles this
  # module when any of them change.
  for file <- @all_files do
    @external_resource file
  end

  @doc false
  # An `@external_resource` only covers files that existed at compile time:
  # a brand-new event struct or sub-translator would leave the hash stale
  # (and skip the reingest it calls for) until something else forced a
  # recompile. Mix calls this before deciding, so also recompile when the
  # set of hashed files itself has changed.
  def __mix_recompile__? do
    Enum.sort(@translator_files ++ Enum.flat_map(@hashed_globs, &Path.wildcard/1)) != @all_files
  end

  @translator_hash @all_files
                   |> Enum.map(fn file ->
                     {:ok, ast} = file |> File.read!() |> Code.string_to_quoted()
                     :erlang.phash2(ast)
                   end)
                   |> then(&:erlang.phash2/1)
                   |> Integer.to_string()

  @doc "Combined AST hash of all translator + domain event modules."
  def translator_hash, do: @translator_hash

  @doc "List of files included in the translator hash (for diagnostics)."
  def hashed_files, do: @all_files
end
