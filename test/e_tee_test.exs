defmodule ETeeTest do
  use ExUnit.Case, async: true

  doctest ETee

  test "renders a realistic run of program output" do
    term =
      ETee.new(40, 6)
      |> ETee.feed("\e[?1049h\e[2J\e[H")
      |> ETee.feed("\e[1;34m~/src\e[0m $ ls\r\n")
      |> ETee.feed("mix.exs  lib  test\r\n")
      |> ETee.feed("\e[1;34m~/src\e[0m $ ")

    assert ETee.screen_text(term) == ["~/src $ ls", "mix.exs  lib  test", "~/src $", "", "", ""]
    assert ETee.alt_screen?(term)
    assert ETee.cursor(term) == {2, 8}
  end

  test "a progress bar redrawing in place leaves one row" do
    term =
      Enum.reduce(0..10, ETee.new(20, 2), fn n, acc ->
        ETee.feed(acc, "\r\e[K#{n * 10}% done")
      end)

    assert ETee.line(term, 0) == "100% done"
    assert ETee.line(term, 1) == ""
  end

  test "output split at every byte boundary parses identically to output fed whole" do
    bytes = "\e[1;31mred\e[0m\r\n\e[38;2;10;20;30mtruecolor\e[0m 世界\e]0;title\a"

    whole = ETee.new(30, 4) |> ETee.feed(bytes)

    byte_at_a_time =
      for <<byte <- bytes>>, reduce: ETee.new(30, 4) do
        acc -> ETee.feed(acc, <<byte>>)
      end

    assert ETee.screen_text(whole) == ETee.screen_text(byte_at_a_time)
    assert ETee.title(whole) == ETee.title(byte_at_a_time)
    assert ETee.cursor(whole) == ETee.cursor(byte_at_a_time)
    assert ETee.row_cells(whole, 1) == ETee.row_cells(byte_at_a_time, 1)
  end

  test "damage narrows to the rows a redraw touched" do
    term = ETee.new(20, 5) |> ETee.feed("a\r\nb\r\nc") |> ETee.clear_damage()

    term = ETee.feed(term, "\e[2;1HX")

    assert ETee.damage(term) == MapSet.new([1])
  end
end
