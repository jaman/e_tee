defmodule ETee.Grid do
  @moduledoc """
  The character grid: a fixed `cols` by `rows` rectangle of cells.

  A row is a list of segments, each covering a span of columns:

      {:text, span, binary, style}   span single-width graphemes sharing one style
      {:wide, grapheme, style}       one double-width grapheme, spanning two columns

  The spans of a row always sum to exactly `cols`. There is no unwritten column: a
  blank is a space, and a blank row is a single segment.

  Writing splits the row at the target columns, drops the columns being replaced, and
  splices the new segments in. Splitting inside a `:wide` segment yields a blank on
  each side, so overwriting either half of a double-width grapheme blanks the other.
  Adjacent segments sharing a style are coalesced when the incoming segment spans
  eight columns or fewer.

  Rows are held in a map keyed by an absolute index. `origin` is the absolute index of
  the top visible row: scrolling the whole screen changes `origin` and drops the rows
  that left, while a scroll region narrower than the screen shuffles its own rows.

  Row and column indices are zero-based screen positions; `origin` appears in no
  argument or return value. Scroll regions are given as `top` inclusive and `bottom`
  exclusive.
  """

  alias ETee.{Cell, Style}

  defstruct lines: %{}, cols: 0, rows: 0, origin: 0, blank_row: []

  @type segment ::
          {:text, pos_integer(), binary(), Style.t()}
          | {:wide, String.t(), Style.t()}
  @type line :: [segment()]
  @type t :: %__MODULE__{
          lines: %{integer() => line()},
          cols: non_neg_integer(),
          rows: non_neg_integer(),
          origin: integer(),
          blank_row: line()
        }
  @type erase_mode :: :to_end | :to_start | :all

  @doc "A blank grid of the given size."
  @spec new(pos_integer(), pos_integer()) :: t()
  def new(cols, rows) when cols > 0 and rows > 0 do
    %__MODULE__{lines: %{}, cols: cols, rows: rows, blank_row: blanks(cols, %Style{})}
  end

  @doc "The cell at a position, or a blank cell when the position is off-grid."
  @spec get(t(), integer(), integer()) :: Cell.t()
  def get(%__MODULE__{} = grid, row, col) do
    if in_bounds?(grid, row, col) do
      grid |> line(row) |> cell_at(col)
    else
      Cell.blank()
    end
  end

  @doc """
  Write a single cell.

  A double-width grapheme spans two columns; one written at the last column becomes a
  blank instead.
  """
  @spec put(t(), integer(), integer(), Cell.t()) :: t()
  def put(%__MODULE__{} = grid, row, col, %Cell{} = cell) do
    if in_bounds?(grid, row, col) do
      {segment, span} = cell_segment(cell, col, grid.cols)
      put_line(grid, row, splice(line(grid, row), col, segment, span))
    else
      grid
    end
  end

  @doc """
  Write a run of single-width printable ASCII starting at `col`.

  The binary is stored as given, without copying. The caller must ensure the bytes are
  printable ASCII and that `col` plus the run length fits within `cols`.
  """
  @spec put_run(t(), integer(), integer(), binary(), Style.t()) :: t()
  def put_run(%__MODULE__{} = grid, _row, _col, <<>>, _style), do: grid

  def put_run(%__MODULE__{} = grid, row, col, text, style) do
    size = byte_size(text)

    if row >= 0 and row < grid.rows and col >= 0 and col + size <= grid.cols do
      put_line(grid, row, splice(line(grid, row), col, [{:text, size, text, style}], size))
    else
      grid
    end
  end

  @doc """
  Write a run of graphemes starting at `col`, given as `{grapheme, width}` pairs.

  Runs of single-width graphemes coalesce into one segment; each double-width grapheme
  becomes its own. The caller must ensure `col` plus the summed widths fits within
  `cols`.
  """
  @spec put_graphemes(t(), integer(), integer(), [{String.t(), 1..2}], Style.t()) :: t()
  def put_graphemes(%__MODULE__{} = grid, _row, _col, [], _style), do: grid

  def put_graphemes(%__MODULE__{} = grid, row, col, pairs, style) do
    span = Enum.reduce(pairs, 0, fn {_grapheme, width}, acc -> acc + width end)

    if row >= 0 and row < grid.rows and col >= 0 and col + span <= grid.cols do
      put_line(grid, row, splice(line(grid, row), col, segments_for(pairs, style), span))
    else
      grid
    end
  end

  @doc "The text of a row, with spacers omitted and blanks rendered as spaces."
  @spec row_text(t(), integer()) :: String.t()
  def row_text(%__MODULE__{} = grid, row) do
    grid |> line(row) |> Enum.map_join(&segment_text/1)
  end

  @doc "Every row's text, top to bottom."
  @spec to_text(t()) :: [String.t()]
  def to_text(%__MODULE__{rows: rows} = grid) do
    Enum.map(0..(rows - 1)//1, &row_text(grid, &1))
  end

  @doc """
  A row as a list of `{text, style}` runs, left to right.

  Runs cover the full width of the row, blanks included. A double-width grapheme is
  returned as a run of its own whose text is that single grapheme.
  """
  @spec row_runs(t(), integer()) :: [{String.t(), Style.t()}]
  def row_runs(%__MODULE__{} = grid, row) do
    grid |> line(row) |> line_runs()
  end

  @doc "A stored line as `{text, style}` runs, for rows held outside the grid."
  @spec line_runs(line()) :: [{String.t(), Style.t()}]
  def line_runs(line) when is_list(line), do: Enum.map(line, &run_of/1)

  defp run_of({:text, _span, binary, style}), do: {binary, style}
  defp run_of({:wide, grapheme, style}), do: {grapheme, style}

  @doc "The cells of a row as a dense list, `cols` long."
  @spec row_cells(t(), integer()) :: [Cell.t()]
  def row_cells(%__MODULE__{} = grid, row) do
    grid |> line(row) |> Enum.flat_map(&segment_cells/1)
  end

  @doc "Blank part or all of a row."
  @spec erase_line(t(), integer(), integer(), erase_mode(), Style.t()) :: t()
  def erase_line(grid, row, col, mode, style \\ %Style{})

  def erase_line(%__MODULE__{} = grid, row, col, :to_end, style),
    do: blank_range(grid, row, col, grid.cols - 1, style)

  def erase_line(%__MODULE__{} = grid, row, col, :to_start, style),
    do: blank_range(grid, row, 0, col, style)

  def erase_line(%__MODULE__{} = grid, row, _col, :all, style),
    do: put_line(grid, row, blank_line(grid, style))

  @doc "Blank part or all of the screen, relative to a cursor position."
  @spec erase_display(t(), integer(), integer(), erase_mode(), Style.t()) :: t()
  def erase_display(grid, row, col, mode, style \\ %Style{})

  def erase_display(%__MODULE__{} = grid, row, col, :to_end, style) do
    grid
    |> erase_line(row, col, :to_end, style)
    |> blank_lines((row + 1)..(grid.rows - 1)//1, style)
  end

  def erase_display(%__MODULE__{} = grid, row, col, :to_start, style) do
    grid
    |> erase_line(row, col, :to_start, style)
    |> blank_lines(0..(row - 1)//1, style)
  end

  def erase_display(%__MODULE__{} = grid, _row, _col, :all, style) do
    blank_lines(grid, 0..(grid.rows - 1)//1, style)
  end

  @doc """
  Scroll a region up, returning the grid and the rows that left the top of it.

  Evicted rows are returned oldest first. Scrolling by more than the region height
  returns at most one region's worth.
  """
  @spec scroll_up(t(), integer(), integer(), pos_integer(), Style.t()) :: {t(), [line()]}
  def scroll_up(grid, top, bottom, count, style \\ %Style{})

  def scroll_up(%__MODULE__{} = grid, top, bottom, count, style) when count > 0 do
    {top, bottom} = clamp_region(grid, top, bottom)

    cond do
      bottom <= top -> {grid, []}
      whole_screen?(grid, top, bottom) -> rotate_up(grid, min(count, grid.rows), style)
      true -> shuffle_up(grid, top, bottom, min(count, bottom - top), style)
    end
  end

  defp rotate_up(grid, count, style) do
    evicted = Enum.map(0..(count - 1)//1, &line(grid, &1))
    keys = Enum.map(0..(count - 1)//1, &(grid.origin + &1))

    grid = %{grid | lines: Map.drop(grid.lines, keys), origin: grid.origin + count}

    {fill_rows(grid, (grid.rows - count)..(grid.rows - 1)//1, style), evicted}
  end

  defp shuffle_up(grid, top, bottom, count, style) do
    evicted = Enum.map(top..(top + count - 1)//1, &line(grid, &1))
    blank = blank_line(grid, style)

    lines =
      Enum.reduce(top..(bottom - 1)//1, grid.lines, fn row, acc ->
        source = row + count
        value = if source < bottom, do: line(grid, source), else: blank
        Map.put(acc, grid.origin + row, value)
      end)

    {%{grid | lines: lines}, evicted}
  end

  @doc "Scroll a region down, discarding rows pushed off the bottom of it."
  @spec scroll_down(t(), integer(), integer(), pos_integer(), Style.t()) :: t()
  def scroll_down(grid, top, bottom, count, style \\ %Style{})

  def scroll_down(%__MODULE__{} = grid, top, bottom, count, style) when count > 0 do
    {top, bottom} = clamp_region(grid, top, bottom)

    cond do
      bottom <= top -> grid
      whole_screen?(grid, top, bottom) -> rotate_down(grid, min(count, grid.rows), style)
      true -> shuffle_down(grid, top, bottom, min(count, bottom - top), style)
    end
  end

  defp rotate_down(grid, count, style) do
    keys = Enum.map((grid.rows - count)..(grid.rows - 1)//1, &(grid.origin + &1))

    grid = %{grid | lines: Map.drop(grid.lines, keys), origin: grid.origin - count}

    fill_rows(grid, 0..(count - 1)//1, style)
  end

  defp shuffle_down(grid, top, bottom, count, style) do
    blank = blank_line(grid, style)

    lines =
      Enum.reduce((bottom - 1)..top//-1, grid.lines, fn row, acc ->
        source = row - count
        value = if source >= top, do: line(grid, source), else: blank
        Map.put(acc, grid.origin + row, value)
      end)

    %{grid | lines: lines}
  end

  defp whole_screen?(grid, top, bottom), do: top == 0 and bottom == grid.rows

  defp fill_rows(grid, range, style) do
    if Style.default?(style) do
      grid
    else
      blank = blank_line(grid, style)
      Enum.reduce(range, grid, fn row, acc -> put_line(acc, row, blank) end)
    end
  end

  @doc "Open blank rows at `row`, pushing the rest of the region down."
  @spec insert_lines(t(), integer(), integer(), integer(), pos_integer(), Style.t()) :: t()
  def insert_lines(grid, row, top, bottom, count, style \\ %Style{})

  def insert_lines(%__MODULE__{} = grid, row, top, bottom, count, style) do
    if row >= top and row < bottom do
      scroll_down(grid, row, bottom, count, style)
    else
      grid
    end
  end

  @doc "Remove rows at `row`, pulling the rest of the region up."
  @spec delete_lines(t(), integer(), integer(), integer(), pos_integer(), Style.t()) :: t()
  def delete_lines(grid, row, top, bottom, count, style \\ %Style{})

  def delete_lines(%__MODULE__{} = grid, row, top, bottom, count, style) do
    if row >= top and row < bottom do
      {scrolled, _evicted} = scroll_up(grid, row, bottom, count, style)
      scrolled
    else
      grid
    end
  end

  @doc "Open blank cells at `col`, pushing the rest of the row right."
  @spec insert_chars(t(), integer(), integer(), pos_integer(), Style.t()) :: t()
  def insert_chars(grid, row, col, count, style \\ %Style{})

  def insert_chars(%__MODULE__{} = grid, row, col, count, style) do
    edit_row(grid, row, col, fn cells ->
      keep = take_cols(cells, grid.cols - col - count)
      blanks(min(count, grid.cols - col), style) ++ keep
    end)
  end

  @doc "Remove cells at `col`, pulling the rest of the row left."
  @spec delete_chars(t(), integer(), integer(), pos_integer(), Style.t()) :: t()
  def delete_chars(grid, row, col, count, style \\ %Style{})

  def delete_chars(%__MODULE__{} = grid, row, col, count, style) do
    edit_row(grid, row, col, fn cells ->
      drop_cols(cells, count) ++ blanks(min(count, grid.cols - col), style)
    end)
  end

  @doc "Blank cells in place, without shifting the rest of the row."
  @spec erase_chars(t(), integer(), integer(), pos_integer(), Style.t()) :: t()
  def erase_chars(grid, row, col, count, style \\ %Style{})

  def erase_chars(%__MODULE__{} = grid, row, col, count, style),
    do: blank_range(grid, row, col, min(col + count - 1, grid.cols - 1), style)

  @doc """
  Resize the grid.

  Growing pads with blank rows at the bottom and blank columns at the right. Shrinking
  drops rows from the top and columns from the right.
  """
  @spec resize(t(), pos_integer(), pos_integer()) :: t()
  def resize(%__MODULE__{} = grid, cols, rows) when cols > 0 and rows > 0 do
    dropped = max(grid.rows - rows, 0)
    resized = new(cols, rows)

    lines =
      for row <- 0..(rows - 1)//1,
          source = row + dropped,
          source < grid.rows,
          cells = refit(line(grid, source), grid.cols, cols),
          cells != resized.blank_row,
          into: %{},
          do: {row, cells}

    %{resized | lines: lines}
  end

  defp refit(cells, old_cols, cols) when cols == old_cols, do: cells
  defp refit(cells, old_cols, cols) when cols < old_cols, do: take_cols(cells, cols)
  defp refit(cells, old_cols, cols), do: compact(cells ++ blanks(cols - old_cols, %Style{}))

  defp edit_row(%__MODULE__{} = grid, row, col, transform) do
    if row >= 0 and row < grid.rows and col >= 0 and col < grid.cols do
      {left, rest} = split_at(line(grid, row), col)
      put_line(grid, row, compact(left ++ transform.(rest)))
    else
      grid
    end
  end

  defp blank_range(%__MODULE__{} = grid, row, from, to, style) do
    from = max(from, 0)
    to = min(to, grid.cols - 1)

    if row < 0 or row >= grid.rows or from > to do
      grid
    else
      span = to - from + 1
      put_line(grid, row, splice(line(grid, row), from, blanks(span, style), span))
    end
  end

  defp blank_lines(%__MODULE__{} = grid, range, style) do
    blank = blank_line(grid, style)

    Enum.reduce(range, grid, fn row, acc ->
      if row >= 0 and row < acc.rows, do: put_line(acc, row, blank), else: acc
    end)
  end

  defp blank_line(grid, style) do
    if Style.default?(style), do: grid.blank_row, else: blanks(grid.cols, style)
  end

  defp blanks(span, _style) when span <= 0, do: []
  defp blanks(span, style), do: [{:text, span, :binary.copy(" ", span), style}]

  defp splice(cells, col, replacement, span) do
    {left, rest} = split_at(cells, col)
    compact(left ++ replacement ++ drop_cols(rest, span))
  end

  defp split_at(cells, col), do: do_split(cells, col, [])

  defp do_split(cells, 0, acc), do: {:lists.reverse(acc), cells}
  defp do_split([], _col, acc), do: {:lists.reverse(acc), []}

  defp do_split([segment | rest], col, acc) do
    span = span(segment)

    if col >= span do
      do_split(rest, col - span, [segment | acc])
    else
      {left, right} = split_segment(segment, col)
      {:lists.reverse([left | acc]), [right | rest]}
    end
  end

  defp split_segment({:text, span, binary, style}, at) do
    {before, after_} = split_text(binary, span, at)
    {{:text, at, before, style}, {:text, span - at, after_, style}}
  end

  defp split_segment({:wide, _grapheme, style}, 1) do
    {{:text, 1, " ", style}, {:text, 1, " ", style}}
  end

  defp split_text(binary, span, at) when byte_size(binary) == span do
    {binary_part(binary, 0, at), binary_part(binary, at, span - at)}
  end

  defp split_text(binary, _span, at), do: String.split_at(binary, at)

  defp take_cols(_cells, count) when count <= 0, do: []
  defp take_cols(cells, count), do: cells |> split_at(count) |> elem(0)

  defp drop_cols(cells, count) when count <= 0, do: cells
  defp drop_cols(cells, count), do: cells |> split_at(count) |> elem(1)

  defp compact(cells) do
    cells
    |> Enum.reduce([], &merge_segment/2)
    |> :lists.reverse()
  end

  defp merge_segment({:text, 0, _binary, _style}, acc), do: acc

  defp merge_segment({:text, span, binary, style}, [{:text, prior, earlier, style} | acc])
       when span <= 8 do
    [{:text, prior + span, earlier <> binary, style} | acc]
  end

  defp merge_segment(segment, acc), do: [segment | acc]

  defp segments_for(pairs, style) do
    pairs
    |> Enum.chunk_by(fn {_grapheme, width} -> width end)
    |> Enum.flat_map(fn
      [{_grapheme, 2} | _] = wide -> Enum.map(wide, fn {g, _} -> {:wide, g, style} end)
      narrow -> [{:text, length(narrow), Enum.map_join(narrow, &elem(&1, 0)), style}]
    end)
  end

  defp cell_segment(%Cell{width: 2, char: char, style: style}, col, cols) when col + 1 < cols do
    {[{:wide, char, style}], 2}
  end

  defp cell_segment(%Cell{width: 2, style: style}, _col, _cols), do: {blanks(1, style), 1}
  defp cell_segment(%Cell{width: 0, style: style}, _col, _cols), do: {blanks(1, style), 1}

  defp cell_segment(%Cell{char: char, style: style}, _col, _cols) do
    {[{:text, 1, char, style}], 1}
  end

  defp cell_at([], _col), do: Cell.blank()

  defp cell_at([segment | rest], col) do
    span = span(segment)
    if col >= span, do: cell_at(rest, col - span), else: segment_cell(segment, col)
  end

  defp segment_cell({:wide, grapheme, style}, 0),
    do: %Cell{char: grapheme, style: style, width: 2}

  defp segment_cell({:wide, _grapheme, style}, 1), do: %Cell{char: "", style: style, width: 0}

  defp segment_cell({:text, span, binary, style}, offset) do
    %Cell{char: grapheme_at(binary, span, offset), style: style, width: 1}
  end

  defp grapheme_at(binary, span, offset) when byte_size(binary) == span do
    binary_part(binary, offset, 1)
  end

  defp grapheme_at(binary, _span, offset), do: String.at(binary, offset)

  defp segment_cells({:wide, grapheme, style}) do
    [%Cell{char: grapheme, style: style, width: 2}, %Cell{char: "", style: style, width: 0}]
  end

  defp segment_cells({:text, span, binary, style}) when byte_size(binary) == span do
    for <<byte <- binary>>, do: %Cell{char: <<byte>>, style: style, width: 1}
  end

  defp segment_cells({:text, _span, binary, style}) do
    for grapheme <- String.graphemes(binary), do: %Cell{char: grapheme, style: style, width: 1}
  end

  defp segment_text({:text, _span, binary, _style}), do: binary
  defp segment_text({:wide, grapheme, _style}), do: grapheme

  defp span({:text, span, _binary, _style}), do: span
  defp span({:wide, _grapheme, _style}), do: 2

  defp line(%__MODULE__{lines: lines, origin: origin, blank_row: blank}, row) do
    Map.get(lines, origin + row, blank)
  end

  defp put_line(%__MODULE__{} = grid, row, cells) do
    cond do
      row < 0 or row >= grid.rows -> grid
      cells == grid.blank_row -> %{grid | lines: Map.delete(grid.lines, grid.origin + row)}
      true -> %{grid | lines: Map.put(grid.lines, grid.origin + row, cells)}
    end
  end

  defp clamp_region(%__MODULE__{} = grid, top, bottom) do
    {max(top, 0), min(bottom, grid.rows)}
  end

  defp in_bounds?(%__MODULE__{} = grid, row, col) do
    row >= 0 and row < grid.rows and col >= 0 and col < grid.cols
  end
end
