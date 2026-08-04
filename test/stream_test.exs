defmodule ETee.StreamTest do
  use ExUnit.Case, async: true

  defp feed(text, rows \\ 5, cols \\ 20) do
    ETee.feed(ETee.new(cols, rows), text)
  end

  test "a fresh screen has scrolled nothing and used no rows beyond the first" do
    emulator = feed("")
    assert ETee.scrolled(emulator) == 0
    assert ETee.used_rows(emulator) == 1
  end

  test "used rows follows the cursor while output stays on screen" do
    emulator = feed("one\r\ntwo\r\nthree")
    assert ETee.scrolled(emulator) == 0
    assert ETee.used_rows(emulator) == 3
  end

  test "output past the last row scrolls and uses the whole screen" do
    emulator = feed(Enum.map_join(1..40, &"line #{&1}\r\n"))
    assert ETee.scrolled(emulator) >= 35
    assert ETee.used_rows(emulator) == 5
  end

  test "erasing the display does not count as scrolling" do
    emulator = feed("\e[2J\e[Hheader")
    assert ETee.scrolled(emulator) == 0
  end

  describe "scrollback_runs/1" do
    test "is empty while everything still fits on screen" do
      assert ETee.scrollback_runs(feed("one\r\ntwo")) == []
    end

    test "holds the styled rows that scrolled off, oldest first" do
      runs = ETee.scrollback_runs(feed("\e[31mred\e[0m\r\na\r\nb\r\nc\r\nd\r\ne\r\nf"))

      assert [{"red", %ETee.Style{fg: 1}} | _rest] = hd(runs)
      assert length(runs) == 2
    end

    test "keeps rows that scrolled off even after the display is erased" do
      before = Enum.map_join(1..8, &"line #{&1}\r\n")

      runs = ETee.scrollback_runs(feed(before <> "\e[2Jafter"))

      assert Enum.any?(runs, fn row -> Enum.any?(row, fn {text, _s} -> text =~ "line 1" end) end)
    end
  end

  test "a stream that erases once still shows as having scrolled" do
    emulator = feed("\e[2J" <> Enum.map_join(1..40, &"line #{&1}\r\n"))
    assert ETee.cleared?(emulator)
    assert ETee.scrolled(emulator) >= 35
  end
end
