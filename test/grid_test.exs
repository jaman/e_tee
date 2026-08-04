defmodule ETee.GridTest do
  use ExUnit.Case, async: true

  alias ETee.{Cell, Grid, Style}

  defp grid, do: Grid.new(10, 4)

  defp write(grid, row, col, text, style \\ nil) do
    style = style || Style.default()

    text
    |> String.graphemes()
    |> Enum.with_index(col)
    |> Enum.reduce(grid, fn {char, c}, acc ->
      Grid.put(acc, row, c, Cell.new(char, style))
    end)
  end

  defp row_text(grid, row), do: Grid.row_text(grid, row) |> String.trim_trailing()

  describe "new/2 and put/get" do
    test "starts blank" do
      assert Grid.get(grid(), 0, 0) == Cell.blank()
      assert row_text(grid(), 0) == ""
    end

    test "writes and reads back" do
      g = write(grid(), 1, 2, "hi")
      assert Grid.get(g, 1, 2).char == "h"
      assert Grid.get(g, 1, 3).char == "i"
      assert row_text(g, 1) == "  hi"
    end

    test "ignores writes outside bounds" do
      g = grid() |> Grid.put(-1, 0, Cell.new("x")) |> Grid.put(0, 99, Cell.new("x"))
      assert row_text(g, 0) == ""
    end

    test "reads outside bounds as blank" do
      assert Grid.get(grid(), 99, 99) == Cell.blank()
    end
  end

  describe "erase" do
    test "erase_line :to_end clears from the column onward" do
      g = write(grid(), 0, 0, "abcdef") |> Grid.erase_line(0, 3, :to_end)
      assert row_text(g, 0) == "abc"
    end

    test "erase_line :to_start clears up to and including the column" do
      g = write(grid(), 0, 0, "abcdef") |> Grid.erase_line(0, 2, :to_start)
      assert Grid.row_text(g, 0) |> String.trim_trailing() == "   def"
    end

    test "erase_line :all clears the row" do
      g = write(grid(), 0, 0, "abcdef") |> Grid.erase_line(0, 3, :all)
      assert row_text(g, 0) == ""
    end

    test "erase_display :to_end clears the cursor row tail and every row below" do
      g =
        grid()
        |> write(0, 0, "aaa")
        |> write(1, 0, "bbb")
        |> write(2, 0, "ccc")
        |> Grid.erase_display(1, 1, :to_end)

      assert row_text(g, 0) == "aaa"
      assert row_text(g, 1) == "b"
      assert row_text(g, 2) == ""
    end

    test "erase_display :all clears everything" do
      g = grid() |> write(0, 0, "aaa") |> write(2, 0, "ccc") |> Grid.erase_display(1, 1, :all)
      assert row_text(g, 0) == ""
      assert row_text(g, 2) == ""
    end
  end

  describe "scrolling" do
    test "scroll_up moves rows up and returns the rows that left the region" do
      g = grid() |> write(0, 0, "one") |> write(1, 0, "two") |> write(2, 0, "three")
      {scrolled, evicted} = Grid.scroll_up(g, 0, 3, 1)

      assert row_text(scrolled, 0) == "two"
      assert row_text(scrolled, 1) == "three"
      assert row_text(scrolled, 2) == ""
      assert length(evicted) == 1
    end

    test "scroll_up honours a region and leaves rows outside it alone" do
      g = grid() |> write(0, 0, "keep") |> write(1, 0, "a") |> write(2, 0, "b")
      {scrolled, _} = Grid.scroll_up(g, 1, 3, 1)

      assert row_text(scrolled, 0) == "keep"
      assert row_text(scrolled, 1) == "b"
      assert row_text(scrolled, 2) == ""
    end

    test "scroll_down pushes rows down within the region" do
      g = grid() |> write(0, 0, "a") |> write(1, 0, "b")
      scrolled = Grid.scroll_down(g, 0, 3, 1)

      assert row_text(scrolled, 0) == ""
      assert row_text(scrolled, 1) == "a"
      assert row_text(scrolled, 2) == "b"
    end

    test "scrolling by more than the region clears it" do
      g = grid() |> write(0, 0, "a") |> write(1, 0, "b")
      {scrolled, evicted} = Grid.scroll_up(g, 0, 3, 9)

      assert row_text(scrolled, 0) == ""
      assert length(evicted) == 3
    end
  end

  describe "line and character editing" do
    test "insert_lines pushes rows down inside the region" do
      g = grid() |> write(0, 0, "a") |> write(1, 0, "b") |> Grid.insert_lines(0, 0, 3, 1)
      assert row_text(g, 0) == ""
      assert row_text(g, 1) == "a"
      assert row_text(g, 2) == "b"
    end

    test "delete_lines pulls rows up inside the region" do
      g = grid() |> write(0, 0, "a") |> write(1, 0, "b") |> Grid.delete_lines(0, 0, 3, 1)
      assert row_text(g, 0) == "b"
      assert row_text(g, 1) == ""
    end

    test "insert_chars shifts the rest of the row right" do
      g = write(grid(), 0, 0, "abcd") |> Grid.insert_chars(0, 1, 2)
      assert row_text(g, 0) == "a  bcd"
    end

    test "delete_chars pulls the rest of the row left" do
      g = write(grid(), 0, 0, "abcdef") |> Grid.delete_chars(0, 1, 2)
      assert row_text(g, 0) == "adef"
    end

    test "erase_chars blanks in place without shifting" do
      g = write(grid(), 0, 0, "abcdef") |> Grid.erase_chars(0, 1, 2)
      assert Grid.row_text(g, 0) |> String.trim_trailing() == "a  def"
    end
  end

  describe "resize/3" do
    test "growing keeps content and pads" do
      g = write(grid(), 0, 0, "hi") |> Grid.resize(20, 6)
      assert g.cols == 20
      assert g.rows == 6
      assert row_text(g, 0) == "hi"
      assert row_text(g, 5) == ""
    end

    test "shrinking drops rows from the top so the last line survives" do
      g =
        grid()
        |> write(0, 0, "one")
        |> write(1, 0, "two")
        |> write(2, 0, "three")
        |> write(3, 0, "four")
        |> Grid.resize(10, 2)

      assert g.rows == 2
      assert row_text(g, 1) == "four"
    end
  end

  describe "wide characters" do
    test "a wide grapheme occupies its cell and a spacer" do
      g = Grid.put(grid(), 0, 0, Cell.new("世"))
      assert Grid.get(g, 0, 0).width == 2
      assert Grid.get(g, 0, 1) == Cell.spacer()
      assert row_text(g, 0) == "世"
    end

    test "overwriting the left half blanks the right half" do
      g = grid() |> Grid.put(0, 2, Cell.new("世")) |> Grid.put(0, 2, Cell.new("x"))
      assert Grid.get(g, 0, 2).char == "x"
      assert Grid.get(g, 0, 3) == Cell.blank()
      assert row_text(g, 0) == "  x"
    end

    test "overwriting the right half blanks the left half" do
      g = grid() |> Grid.put(0, 2, Cell.new("世")) |> Grid.put(0, 3, Cell.new("x"))
      assert Grid.get(g, 0, 2) == Cell.blank()
      assert Grid.get(g, 0, 3).char == "x"
      assert row_text(g, 0) == "   x"
    end

    test "a run written across a wide grapheme breaks it cleanly" do
      g = grid() |> Grid.put(0, 4, Cell.new("世")) |> Grid.put_run(0, 0, "abcde", Style.default())
      assert row_text(g, 0) == "abcde"
      assert Grid.get(g, 0, 5) == Cell.blank()
    end

    test "a wide grapheme at the last column is refused rather than split" do
      g = Grid.put(grid(), 0, 9, Cell.new("世"))
      assert Grid.get(g, 0, 9) == Cell.blank()
      assert row_text(g, 0) == ""
    end

    test "row_cells stays cols long with a wide grapheme present" do
      g = Grid.put(grid(), 0, 0, Cell.new("世"))
      cells = Grid.row_cells(g, 0)
      assert length(cells) == 10
      assert Enum.at(cells, 0).width == 2
      assert Enum.at(cells, 1).width == 0
    end
  end

  describe "row_runs/2" do
    test "a blank row is one run spanning the width" do
      assert [{text, style}] = Grid.row_runs(grid(), 0)
      assert text == "          "
      assert style == Style.default()
    end

    test "runs cover the full width and preserve order and style" do
      red = Style.apply_sgr(Style.default(), [[31]])
      g = Grid.put_run(grid(), 0, 0, "abc", red)

      runs = Grid.row_runs(g, 0)

      assert [{"abc", ^red}, {"       ", _}] = runs
      assert runs |> Enum.map(fn {t, _} -> t end) |> Enum.join() == "abc       "
    end

    test "a wide grapheme is its own run" do
      g = Grid.put(grid(), 0, 0, Cell.new("世"))
      assert [{"世", _}, {_blank, _}] = Grid.row_runs(g, 0)
    end

    test "runs joined equal row_text" do
      g = grid() |> Grid.put_run(0, 2, "hi", Style.default()) |> Grid.put(0, 6, Cell.new("界"))
      joined = g |> Grid.row_runs(0) |> Enum.map_join(fn {t, _} -> t end)
      assert joined == Grid.row_text(g, 0)
    end
  end

  describe "many small writes" do
    test "writing one character at a time matches writing the run at once" do
      style = Style.default()

      one_at_a_time =
        Enum.reduce(0..7, grid(), fn col, acc ->
          Grid.put_run(acc, 0, col, String.at("abcdefgh", col), style)
        end)

      assert row_text(one_at_a_time, 0) == "abcdefgh"

      assert Grid.row_cells(one_at_a_time, 0) ==
               Grid.row_cells(write(grid(), 0, 0, "abcdefgh"), 0)
    end

    test "interleaved styled writes keep their own styles" do
      red = Style.apply_sgr(Style.default(), [[31]])
      blue = Style.apply_sgr(Style.default(), [[34]])

      g =
        grid()
        |> Grid.put_run(0, 0, "aaaa", red)
        |> Grid.put_run(0, 1, "bb", blue)

      assert row_text(g, 0) == "abba"
      assert Grid.get(g, 0, 0).style == red
      assert Grid.get(g, 0, 1).style == blue
      assert Grid.get(g, 0, 2).style == blue
      assert Grid.get(g, 0, 3).style == red
    end
  end
end
