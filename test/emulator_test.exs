defmodule ETee.EmulatorTest do
  use ExUnit.Case, async: true

  alias ETee.{Emulator, Grid, Scrollback, Style}

  defp emu(cols \\ 10, rows \\ 4, opts \\ []), do: Emulator.new(cols, rows, opts)
  defp feed(emulator, bytes), do: Emulator.feed(emulator, bytes)

  defp line(emulator, row),
    do: emulator |> Emulator.grid() |> Grid.row_text(row) |> String.trim_trailing()

  defp lines(emulator),
    do: emulator |> Emulator.grid() |> Grid.to_text() |> Enum.map(&String.trim_trailing/1)

  defp cursor(emulator), do: Emulator.cursor(emulator)

  describe "printing" do
    test "writes text and advances the cursor" do
      e = emu() |> feed("hi")
      assert line(e, 0) == "hi"
      assert cursor(e) == {0, 2}
    end

    test "wraps to the next row when the row fills" do
      e = emu(5, 4) |> feed("abcdefg")
      assert line(e, 0) == "abcde"
      assert line(e, 1) == "fg"
      assert cursor(e) == {1, 2}
    end

    test "defers the wrap until another character arrives" do
      e = emu(5, 4) |> feed("abcde")
      assert cursor(e) == {0, 4}
      assert line(e, 1) == ""

      e = feed(e, "f")
      assert cursor(e) == {1, 1}
      assert line(e, 1) == "f"
    end

    test "a newline after an exactly full row does not leave a blank row" do
      e = emu(5, 4) |> feed("abcde\r\nxy")
      assert line(e, 0) == "abcde"
      assert line(e, 1) == "xy"
    end

    test "does not wrap when autowrap is off" do
      e = emu(5, 4) |> feed("\e[?7l") |> feed("abcdefg")
      assert line(e, 0) == "abcdg"
      assert cursor(e) == {0, 4}
    end

    test "scrolls when wrapping off the last row" do
      e = emu(3, 2) |> feed("abcdef") |> feed("ghi")
      assert lines(e) == ["def", "ghi"]
    end
  end

  describe "C0 controls" do
    test "carriage return and line feed" do
      e = emu() |> feed("ab\r\ncd")
      assert line(e, 0) == "ab"
      assert line(e, 1) == "cd"
    end

    test "backspace moves left without erasing" do
      e = emu() |> feed("abc\bX")
      assert line(e, 0) == "abX"
    end

    test "backspace stops at column zero" do
      e = emu() |> feed("\b\b\ba")
      assert cursor(e) == {0, 1}
    end

    test "tab advances to the next eight column stop" do
      e = emu(20, 4) |> feed("a\tb")
      assert cursor(e) == {0, 9}
      assert line(e, 0) == "a       b"
    end

    test "tab stops can be set and cleared" do
      e = emu(20, 4) |> feed("\e[3g") |> feed("   \eH") |> feed("\r\ta")
      assert cursor(e) == {0, 4}
    end
  end

  describe "cursor movement" do
    test "absolute positioning is one-based" do
      e = emu() |> feed("\e[2;3H") |> feed("x")
      assert line(e, 1) == "  x"
    end

    test "positioning with no parameters homes the cursor" do
      e = emu() |> feed("\e[2;3H\e[H") |> feed("x")
      assert line(e, 0) == "x"
    end

    test "relative movement clamps at the edges" do
      e = emu() |> feed("\e[100A\e[100D") |> feed("x")
      assert cursor(e) == {0, 1}

      e = emu() |> feed("\e[100B\e[100C") |> feed("y")
      assert line(e, 3) == "         y"
    end

    test "column and row absolute" do
      e = emu() |> feed("\e[5G") |> feed("x")
      assert line(e, 0) == "    x"

      e = emu() |> feed("\e[3d") |> feed("y")
      assert line(e, 2) == "y"
    end

    test "save and restore via escape sequences" do
      e = emu() |> feed("\e[2;5H\e7\e[1;1H\e8") |> feed("x")
      assert line(e, 1) == "    x"
    end

    test "save and restore via csi" do
      e = emu() |> feed("\e[2;5H\e[s\e[1;1H\e[u") |> feed("x")
      assert line(e, 1) == "    x"
    end
  end

  describe "erasing" do
    test "erase to end of line" do
      e = emu() |> feed("abcdef\e[1;4H\e[K")
      assert line(e, 0) == "abc"
    end

    test "erase whole line" do
      e = emu() |> feed("abcdef\e[2K")
      assert line(e, 0) == ""
    end

    test "erase to end of display" do
      e = emu() |> feed("aaa\r\nbbb\r\nccc\e[2;2H\e[J")
      assert lines(e) == ["aaa", "b", "", ""]
    end

    test "erase whole display" do
      e = emu() |> feed("aaa\r\nbbb\e[2J")
      assert lines(e) == ["", "", "", ""]
    end

    test "erase in display does not move the cursor" do
      e = emu() |> feed("abc\e[2J")
      assert cursor(e) == {0, 3}
    end
  end

  describe "line and character editing" do
    test "insert and delete lines" do
      e = emu() |> feed("aaa\r\nbbb\e[1;1H\e[L")
      assert lines(e) == ["", "aaa", "bbb", ""]

      e = feed(e, "\e[M")
      assert lines(e) == ["aaa", "bbb", "", ""]
    end

    test "insert and delete characters" do
      e = emu() |> feed("abcd\e[1;2H\e[2@")
      assert line(e, 0) == "a  bcd"

      e = emu() |> feed("abcdef\e[1;2H\e[2P")
      assert line(e, 0) == "adef"
    end

    test "erase characters blanks without shifting" do
      e = emu() |> feed("abcdef\e[1;2H\e[2X")
      assert Grid.row_text(Emulator.grid(e), 0) |> String.trim_trailing() == "a  def"
    end

    test "insert mode shifts existing text right" do
      e = emu() |> feed("abcd\e[1;1H\e[4hXY")
      assert line(e, 0) == "XYabcd"
    end
  end

  describe "scroll regions" do
    test "line feed at the region bottom scrolls only the region" do
      e = emu() |> feed("\e[2;3r") |> feed("\e[2;1Haaa\r\nbbb\r\nccc")
      assert lines(e) == ["", "bbb", "ccc", ""]
    end

    test "reverse index at the region top scrolls the region down" do
      e = emu() |> feed("\e[1;3r\e[1;1Haaa\r\nbbb") |> feed("\e[1;1H\eM")
      assert lines(e) == ["", "aaa", "bbb", ""]
    end

    test "resetting the region restores full screen scrolling" do
      e = emu() |> feed("\e[2;3r\e[r\e[4;1Hlast\r\n") |> feed("more")
      assert line(e, 3) == "more"
    end

    test "explicit scroll up and down" do
      e = emu() |> feed("aaa\r\nbbb\e[S")
      assert lines(e) == ["bbb", "", "", ""]

      e = emu() |> feed("aaa\r\nbbb\e[T")
      assert lines(e) == ["", "aaa", "bbb", ""]
    end

    test "origin mode makes positioning relative to the region" do
      e = emu() |> feed("\e[2;4r\e[?6h\e[1;1H") |> feed("x")
      assert line(e, 1) == "x"
    end
  end

  describe "styling" do
    test "stamps the current style into cells" do
      e = emu() |> feed("\e[1;31ma")
      cell = Grid.get(Emulator.grid(e), 0, 0)
      assert cell.char == "a"
      assert cell.style.fg == 1
      assert Style.bold?(cell.style)
    end

    test "reset returns to the default style" do
      e = emu() |> feed("\e[31ma\e[0mb")
      assert Grid.get(Emulator.grid(e), 0, 1).style == Style.default()
    end

    test "erasing carries the current background" do
      e = emu() |> feed("\e[44m\e[2J")
      assert Grid.get(Emulator.grid(e), 1, 1).style.bg == 4
    end
  end

  describe "alternate screen" do
    test "switching preserves and restores the primary grid" do
      e = emu() |> feed("primary")
      e = feed(e, "\e[?1049h")
      assert line(e, 0) == ""
      assert Emulator.alt_screen?(e)

      e = feed(e, "\e[Halternate")
      assert line(e, 0) == "alternate"

      e = feed(e, "\e[?1049l")
      refute Emulator.alt_screen?(e)
      assert line(e, 0) == "primary"
    end

    test "entering the alternate screen leaves the cursor where it was" do
      e = emu() |> feed("primary") |> feed("\e[?1049h")
      assert cursor(e) == {0, 7}
    end

    test "the cursor is restored with the primary grid" do
      e = emu() |> feed("\e[3;4H\e[?1049h\e[1;1H\e[?1049l")
      assert cursor(e) == {2, 3}
    end

    test "alternate screen does not feed scrollback" do
      e = emu(5, 2, scrollback: 100) |> feed("\e[?1049h") |> feed("a\r\nb\r\nc\r\nd")
      assert Scrollback.size(Emulator.scrollback(e)) == 0
    end
  end

  describe "modes" do
    test "cursor visibility" do
      assert Emulator.cursor_visible?(emu())
      refute emu() |> feed("\e[?25l") |> Emulator.cursor_visible?()
      assert emu() |> feed("\e[?25l\e[?25h") |> Emulator.cursor_visible?()
    end

    test "bracketed paste and focus reporting are reported to the consumer" do
      e = emu() |> feed("\e[?2004h\e[?1004h")
      assert Emulator.mode?(e, :bracketed_paste)
      assert Emulator.mode?(e, :focus_events)
    end

    test "mouse tracking mode is reported" do
      e = emu() |> feed("\e[?1002h\e[?1006h")
      assert Emulator.mode?(e, :mouse_buttons)
      assert Emulator.mode?(e, :mouse_sgr)
    end
  end

  describe "scrollback" do
    test "rows scrolled off the top are captured" do
      e = emu(5, 2, scrollback: 10) |> feed("a\r\nb\r\nc\r\nd")
      assert Scrollback.size(Emulator.scrollback(e)) == 2
      assert lines(e) == ["c", "d"]
    end

    test "is bounded" do
      e =
        Enum.reduce(1..20, emu(5, 2, scrollback: 3), fn n, acc ->
          feed(acc, "#{rem(n, 10)}\r\n")
        end)

      assert Scrollback.size(Emulator.scrollback(e)) == 3
    end

    test "erase display with parameter three clears it" do
      e = emu(5, 2, scrollback: 10) |> feed("a\r\nb\r\nc\r\nd") |> feed("\e[3J")
      assert Scrollback.size(Emulator.scrollback(e)) == 0
    end
  end

  describe "OSC" do
    test "sets the window title" do
      assert emu() |> feed("\e]0;my title\a") |> Emulator.title() == "my title"
      assert emu() |> feed("\e]2;other\e\\") |> Emulator.title() == "other"
    end

    test "hyperlinks attach to the cells written while open" do
      e = emu() |> feed("\e]8;;https://example.com\alink\e]8;;\amore")
      assert Grid.get(Emulator.grid(e), 0, 0).style.hyperlink == "https://example.com"
      assert Grid.get(Emulator.grid(e), 0, 4).style.hyperlink == nil
    end

    test "an sgr reset leaves an open hyperlink alone" do
      e = emu() |> feed("\e]8;;https://example.com\a\e[0ma")
      assert Grid.get(Emulator.grid(e), 0, 0).style.hyperlink == "https://example.com"
    end
  end

  describe "wide characters" do
    test "a wide grapheme advances two columns" do
      e = emu() |> feed("世界")
      assert cursor(e) == {0, 4}
      assert line(e, 0) == "世界"
    end

    test "a wide grapheme that will not fit wraps instead of splitting" do
      e = emu(5, 4) |> feed("abcd世")
      assert line(e, 0) == "abcd"
      assert line(e, 1) == "世"
    end
  end

  describe "reset and alignment" do
    test "full reset clears the screen and the style" do
      e = emu() |> feed("\e[31mabc\e[2;2H\ec")
      assert lines(e) == ["", "", "", ""]
      assert cursor(e) == {0, 0}
      e = feed(e, "x")
      assert Grid.get(Emulator.grid(e), 0, 0).style == Style.default()
    end

    test "the alignment pattern fills the screen" do
      e = emu(3, 2) |> feed("\e#8")
      assert lines(e) == ["EEE", "EEE"]
    end
  end

  describe "resize/3" do
    test "keeps content and clamps the cursor" do
      e = emu(10, 4) |> feed("\e[4;9Hx") |> Emulator.resize(6, 2)
      {row, col} = cursor(e)
      assert row < 2 and col < 6
      assert Emulator.grid(e).cols == 6
    end

    test "resets a scroll region that no longer fits" do
      e = emu(10, 4) |> feed("\e[2;4r") |> Emulator.resize(10, 2)
      e = feed(e, "\e[1;1Ha\r\nb\r\nc")
      assert lines(e) == ["b", "c"]
    end
  end

  describe "damage" do
    test "reports rows touched since the last clear" do
      e = emu() |> feed("a\r\nb")
      assert Emulator.damage(e) == MapSet.new([0, 1])

      e = Emulator.clear_damage(e)
      assert Emulator.damage(e) == MapSet.new()

      e = feed(e, "\e[3;1Hc")
      assert Emulator.damage(e) == MapSet.new([2])
    end

    test "a scroll marks every row of the region" do
      e = emu(5, 3) |> Emulator.clear_damage() |> feed("\e[S")
      assert Emulator.damage(e) == MapSet.new([0, 1, 2])
    end
  end

  describe "feed/2 across chunk boundaries" do
    test "a sequence split mid parameter still applies" do
      e = emu() |> feed("\e[1;3") |> feed("1mX")
      cell = Grid.get(Emulator.grid(e), 0, 0)
      assert Style.bold?(cell.style)
      assert cell.style.fg == 1
    end
  end
end
