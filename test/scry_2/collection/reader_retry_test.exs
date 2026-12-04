defmodule Scry2.Collection.ReaderRetryTest do
  use ExUnit.Case, async: true

  alias Scry2.Collection.Reader
  alias Scry2.MtgaMemory.TestBackend

  defp snapshot do
    %{
      cards: [{70_001, 1}, {70_002, 2}],
      wildcards: %{common: 1, uncommon: 2, rare: 3, mythic: 4},
      gold: 100,
      gems: 200,
      vault_progress: 0.0,
      boosters: [],
      build_hint: nil,
      reader_version: "retry-fixture",
      cards_version: nil
    }
  end

  defp responses(values) do
    TestBackend.set_fixture(
      processes: [%{pid: 42, name: "MTGA.exe", cmdline: "MTGA.exe"}],
      maps: [
        %{start: 0x1000, end_addr: 0x2000, perms: "r--p", path: "MTGA.exe"},
        %{start: 0x3000, end_addr: 0x4000, perms: "r-xp", path: "mono-2.0-bdwgc.dll"},
        %{start: 0x5000, end_addr: 0x6000, perms: "r-xp", path: "UnityPlayer.dll"}
      ],
      memory: [{0x1000, <<0x4D, 0x5A>>}],
      walker_responses: values
    )
  end

  test "retries only transient exhausted reads and returns validated walker data" do
    responses([{:error, :read_budget_exhausted}, {:error, :read_budget_exhausted}, snapshot()])
    assert {:ok, result} = Reader.read(mem: TestBackend)
    assert result.reader_confidence == "walker"
    assert result.card_count == 2
    assert result.total_copies == 3
  end

  test "stops after three exhausted reads instead of looping indefinitely" do
    exhausted = {:error, :read_budget_exhausted}
    responses([exhausted, exhausted, exhausted, {:error, :remaining_marker}, snapshot()])
    assert {:error, :no_cards_array_found} = Reader.read(mem: TestBackend)
    assert TestBackend.walk_collection(42) == {:error, :remaining_marker}
    assert {:ok, _} = TestBackend.walk_collection(42)
  end

  test "does not retry a genuine class-layout error" do
    responses([{:error, {:class_not_found, "PAPA"}}, {:error, :remaining_marker}])
    assert {:error, :no_cards_array_found} = Reader.read(mem: TestBackend)
    assert TestBackend.walk_collection(42) == {:error, :remaining_marker}
  end
end
