# Manual test for an isolated Windows Erlang/Elixir runtime with the new NIF.
# Intentionally not named *_test.exs: CI cannot provide a logged-in MTGA.
# See docs/windows-collection.md. No Scry application or database is started.
ExUnit.start()

defmodule WindowsCollectionSmokeTest do
  use ExUnit.Case, async: false

  alias Scry2.Collection.Reader
  alias Scry2.Collection.Reader.{Discovery, SelfCheck}
  alias Scry2.MtgaMemory.Nif

  test "the Windows DLL returns the live collection through Elixir" do
    expected_dir = System.fetch_env!("SCRY2_SMOKE_APP_DIR")
    normalize = fn path -> path |> String.replace("\\", "/") |> String.downcase() end
    assert normalize.(Application.app_dir(:scry_2)) == normalize.(expected_dir)
    refute Enum.any?(Application.started_applications(), fn {name, _, _} -> name == :scry_2 end)

    assert Nif.ping() == :pong
    assert {:ok, pid} = Discovery.find_mtga(Nif)
    assert {:ok, maps} = Nif.list_maps(pid)
    assert SelfCheck.discovery_ok?(maps) == :ok
    assert SelfCheck.access_channel_ok?(Nif, pid, maps) == :ok
    Application.put_env(:scry_2, Scry2.MtgaMemory, impl: Nif)
    assert {:ok, result} = Reader.read(mem: Nif)
    assert result.reader_confidence == "walker"
    assert result.card_count > 0
    assert Process.whereis(Scry2.Repo) == nil

    IO.puts("Windows Elixir reader verified: #{result.card_count} distinct cards")
  end
end
