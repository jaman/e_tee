defmodule ETee.Emulator do
  @moduledoc """
  Applies parser events to a grid: the terminal's actual behaviour.

  The emulator holds everything a program can observe about the screen: cursor,
  styles, scroll region, modes, tab stops, scrollback, and title. Feed it bytes,
  read the grid.

  Row and column indices are zero-based throughout, including `cursor/1`, even
  though the escape sequences that set them are one-based.

  Damage is the set of rows whose content changed since the last `clear_damage/1`.
  """

  alias ETee.{Cell, CharacterWidth, Grid, Parser, Scrollback, Style}

  defstruct [
    :grid,
    :parser,
    :scrollback,
    cursor: {0, 0},
    saved_cursor: nil,
    style: %Style{},
    saved_grid: nil,
    scroll_top: 0,
    scroll_bottom: 0,
    pending_wrap: false,
    alt_screen?: false,
    title: "",
    tabs: nil,
    damage: nil,
    modes: %{},
    cleared?: false
  ]

  @type t :: %__MODULE__{}
  @type mode ::
          :autowrap
          | :cursor_visible
          | :origin
          | :insert
          | :bracketed_paste
          | :focus_events
          | :app_cursor_keys
          | :app_keypad
          | :mouse_x10
          | :mouse_normal
          | :mouse_buttons
          | :mouse_any
          | :mouse_sgr
          | :mouse_utf8

  @tab_width 8
  @default_modes %{autowrap: true, cursor_visible: true}

  @doc """
  A blank terminal.

  Options:

    * `:scrollback` — rows of history to retain, default 1000
  """
  @spec new(pos_integer(), pos_integer(), keyword()) :: t()
  def new(cols, rows, opts \\ []) when cols > 0 and rows > 0 do
    %__MODULE__{
      grid: Grid.new(cols, rows),
      parser: Parser.new(),
      scrollback: Scrollback.new(Keyword.get(opts, :scrollback, 1000)),
      scroll_bottom: rows,
      tabs: default_tabs(cols),
      damage: MapSet.new(),
      modes: @default_modes
    }
  end

  @doc "Feed bytes to the terminal."
  @spec feed(t(), binary()) :: t()
  def feed(%__MODULE__{} = emulator, bytes) when is_binary(bytes) do
    {parser, events} = Parser.parse(emulator.parser, bytes)
    Enum.reduce(events, %{emulator | parser: parser}, &apply_event(&2, &1))
  end

  @doc "The visible grid."
  @spec grid(t()) :: Grid.t()
  def grid(%__MODULE__{grid: grid}), do: grid

  @doc "The cursor position as `{row, col}`, zero-based."
  @spec cursor(t()) :: {non_neg_integer(), non_neg_integer()}
  def cursor(%__MODULE__{cursor: cursor}), do: cursor

  @doc "The style subsequent text will be written with."
  @spec style(t()) :: Style.t()
  def style(%__MODULE__{style: style}), do: style

  @doc "The window title last set by OSC 0 or OSC 2."
  @spec title(t()) :: String.t()
  def title(%__MODULE__{title: title}), do: title

  @doc "Rows that have scrolled off the top of the primary screen."
  @spec scrollback(t()) :: Scrollback.t()
  def scrollback(%__MODULE__{scrollback: scrollback}), do: scrollback

  @doc "True while the alternate screen is in use."
  @spec alt_screen?(t()) :: boolean()
  def alt_screen?(%__MODULE__{alt_screen?: alt}), do: alt

  @doc "True once the program has erased the whole display."
  @spec cleared?(t()) :: boolean()
  def cleared?(%__MODULE__{cleared?: cleared}), do: cleared

  @doc """
  How many rows that scrolled off the top are still held.

  Bounded by the `:scrollback` limit given to `new/3`: rows dropped past that limit are
  not counted. Rows evicted while the alternate screen is in use are never captured.
  """
  @spec scrolled(t()) :: non_neg_integer()
  def scrolled(%__MODULE__{scrollback: scrollback}), do: Scrollback.size(scrollback)

  @doc """
  How many rows of the screen the program has written.

  Once anything has scrolled off the top this is the full row count. Otherwise it is the
  cursor row plus one, capped at the row count.
  """
  @spec used_rows(t()) :: pos_integer()
  def used_rows(%__MODULE__{grid: grid} = emulator) do
    if scrolled(emulator) > 0 do
      grid.rows
    else
      {row, _column} = cursor(emulator)
      min(row + 1, grid.rows)
    end
  end

  @doc """
  True when the program has been painting a screen rather than printing output.

  True while the alternate screen is in use, and true once the whole display has been
  erased provided `scrolled/1` is still zero. Anything scrolling off the top makes it
  false again.
  """
  @spec full_screen?(t()) :: boolean()
  def full_screen?(%__MODULE__{} = emulator) do
    alt_screen?(emulator) or (cleared?(emulator) and scrolled(emulator) == 0)
  end

  @doc "True unless the program has hidden the cursor."
  @spec cursor_visible?(t()) :: boolean()
  def cursor_visible?(%__MODULE__{} = emulator), do: mode?(emulator, :cursor_visible)

  @doc "Whether a mode the program can set is currently on."
  @spec mode?(t(), mode()) :: boolean()
  def mode?(%__MODULE__{modes: modes}, mode), do: Map.get(modes, mode, false)

  @doc """
  Rows whose content changed since the last `clear_damage/1`.

  Operations touching the whole screen are recorded as such; the set is materialised
  on this call.
  """
  @spec damage(t()) :: MapSet.t(non_neg_integer())
  def damage(%__MODULE__{damage: :all, grid: grid}), do: MapSet.new(0..(grid.rows - 1)//1)
  def damage(%__MODULE__{damage: damage}), do: damage

  @doc "Forget which rows are dirty, after painting them."
  @spec clear_damage(t()) :: t()
  def clear_damage(%__MODULE__{} = emulator), do: %{emulator | damage: MapSet.new()}

  @doc """
  Resize the terminal.

  The cursor is clamped into the new bounds and a scroll region that no longer fits
  is reset to the full screen.
  """
  @spec resize(t(), pos_integer(), pos_integer()) :: t()
  def resize(%__MODULE__{} = emulator, cols, rows) when cols > 0 and rows > 0 do
    {row, col} = emulator.cursor
    saved = emulator.saved_grid && Grid.resize(emulator.saved_grid, cols, rows)

    %{
      emulator
      | grid: Grid.resize(emulator.grid, cols, rows),
        saved_grid: saved,
        cursor: {min(row, rows - 1), min(col, cols - 1)},
        tabs: default_tabs(cols),
        pending_wrap: false
    }
    |> reset_region_if_unfit(rows)
    |> damage_all()
  end

  defp reset_region_if_unfit(emulator, rows) do
    if emulator.scroll_bottom > rows or emulator.scroll_top >= rows do
      %{emulator | scroll_top: 0, scroll_bottom: rows}
    else
      emulator
    end
  end

  defp apply_event(emulator, {:print, text}), do: print(emulator, text)
  defp apply_event(emulator, {:execute, byte}), do: execute(emulator, byte)

  defp apply_event(emulator, {:csi, final, params, inter, private}),
    do: csi(emulator, final, params, inter, private)

  defp apply_event(emulator, {:esc, final, inter}), do: esc(emulator, final, inter)
  defp apply_event(emulator, {:osc, payload}), do: osc(emulator, payload)

  defp print(emulator, text) do
    cond do
      mode?(emulator, :insert) ->
        text |> String.graphemes() |> Enum.reduce(emulator, &put_grapheme(&2, &1))

      CharacterWidth.printable_ascii?(text) ->
        print_ascii(emulator, text)

      true ->
        print_graphemes(emulator, measure(String.graphemes(text)))
    end
  end

  defp measure(graphemes) do
    for grapheme <- graphemes,
        width = CharacterWidth.grapheme(grapheme),
        width > 0,
        do: {grapheme, width}
  end

  defp print_graphemes(emulator, []), do: emulator

  defp print_graphemes(emulator, pairs) do
    emulator = resolve_pending_wrap(emulator)
    {row, col} = emulator.cursor
    cols = emulator.grid.cols
    {batch, span, rest} = take_fitting(pairs, col, cols, [], 0)

    case batch do
      [] -> wrap_and_retry(emulator, pairs)
      _ -> write_batch(emulator, row, col, batch, span, cols, rest)
    end
  end

  defp write_batch(emulator, row, col, batch, span, cols, rest) do
    grid = Grid.put_graphemes(emulator.grid, row, col, batch, emulator.style)

    emulator
    |> Map.put(:grid, grid)
    |> damage_row(row)
    |> advance(row, col + span, cols)
    |> continue_graphemes(rest)
  end

  defp wrap_and_retry(emulator, pairs) do
    if mode?(emulator, :autowrap) do
      emulator |> wrap_line() |> print_graphemes(pairs)
    else
      emulator
    end
  end

  defp continue_graphemes(emulator, []), do: emulator

  defp continue_graphemes(emulator, rest) do
    if mode?(emulator, :autowrap), do: print_graphemes(emulator, rest), else: emulator
  end

  defp take_fitting([], _col, _cols, acc, span), do: {:lists.reverse(acc), span, []}

  defp take_fitting([{_grapheme, width} = pair | rest], col, cols, acc, span) do
    if col + span + width > cols do
      {:lists.reverse(acc), span, [pair | rest]}
    else
      take_fitting(rest, col, cols, [pair | acc], span + width)
    end
  end

  defp print_ascii(emulator, <<>>), do: emulator

  defp print_ascii(emulator, text) do
    emulator = resolve_pending_wrap(emulator)
    {row, col} = emulator.cursor
    cols = emulator.grid.cols
    available = cols - col

    if available <= 0 do
      emulator
    else
      size = min(byte_size(text), available)
      <<run::binary-size(^size), rest::binary>> = text

      emulator = %{emulator | grid: Grid.put_run(emulator.grid, row, col, run, emulator.style)}

      emulator
      |> damage_row(row)
      |> advance(row, col + size, cols)
      |> continue_ascii(rest)
    end
  end

  defp continue_ascii(emulator, <<>>), do: emulator

  defp continue_ascii(emulator, rest) do
    if mode?(emulator, :autowrap) do
      print_ascii(emulator, rest)
    else
      overwrite_last_column(emulator, binary_part(rest, byte_size(rest) - 1, 1))
    end
  end

  defp overwrite_last_column(emulator, byte) do
    {row, _col} = emulator.cursor
    grid = Grid.put_run(emulator.grid, row, emulator.grid.cols - 1, byte, emulator.style)
    %{emulator | grid: grid} |> damage_row(row)
  end

  defp put_grapheme(emulator, grapheme) do
    case CharacterWidth.grapheme(grapheme) do
      0 -> emulator
      width -> place(emulator, grapheme, width)
    end
  end

  defp place(emulator, grapheme, width) do
    emulator = resolve_pending_wrap(emulator)
    {_row, col} = emulator.cursor

    if col + width > emulator.grid.cols and mode?(emulator, :autowrap) do
      emulator |> wrap_line() |> write_grapheme(grapheme, width)
    else
      write_grapheme(emulator, grapheme, width)
    end
  end

  defp resolve_pending_wrap(%{pending_wrap: false} = emulator), do: emulator

  defp resolve_pending_wrap(emulator) do
    emulator |> Map.put(:pending_wrap, false) |> wrap_line()
  end

  defp wrap_line(emulator) do
    emulator |> line_feed() |> carriage_return()
  end

  defp write_grapheme(emulator, grapheme, width) do
    {row, col} = emulator.cursor
    cols = emulator.grid.cols

    if col + width > cols do
      emulator
    else
      grid =
        emulator.grid
        |> maybe_insert(row, col, width, emulator)
        |> Grid.put(row, col, %Cell{char: grapheme, style: emulator.style, width: width})

      advance(%{emulator | grid: grid} |> damage_row(row), row, col + width, cols)
    end
  end

  defp maybe_insert(grid, row, col, width, emulator) do
    if mode?(emulator, :insert) do
      Grid.insert_chars(grid, row, col, width, emulator.style)
    else
      grid
    end
  end

  defp advance(emulator, row, next_col, cols) when next_col >= cols do
    %{emulator | cursor: {row, cols - 1}, pending_wrap: mode?(emulator, :autowrap)}
  end

  defp advance(emulator, row, next_col, _cols) do
    %{emulator | cursor: {row, next_col}, pending_wrap: false}
  end

  defp execute(emulator, 0x08), do: backspace(emulator)
  defp execute(emulator, 0x09), do: tab_forward(emulator, 1)
  defp execute(emulator, byte) when byte in [0x0A, 0x0B, 0x0C], do: line_feed(emulator)
  defp execute(emulator, 0x0D), do: carriage_return(emulator)
  defp execute(emulator, _byte), do: emulator

  defp backspace(emulator) do
    {row, col} = emulator.cursor
    %{emulator | cursor: {row, max(col - 1, 0)}, pending_wrap: false}
  end

  defp carriage_return(emulator) do
    {row, _col} = emulator.cursor
    %{emulator | cursor: {row, 0}, pending_wrap: false}
  end

  defp line_feed(emulator) do
    {row, col} = emulator.cursor

    cond do
      row == emulator.scroll_bottom - 1 ->
        emulator |> scroll_region_up(1, true) |> Map.put(:pending_wrap, false)

      row < emulator.grid.rows - 1 ->
        %{emulator | cursor: {row + 1, col}, pending_wrap: false}

      true ->
        %{emulator | pending_wrap: false}
    end
  end

  defp reverse_index(emulator) do
    {row, col} = emulator.cursor

    if row == emulator.scroll_top do
      scroll_region_down(emulator, 1)
    else
      %{emulator | cursor: {max(row - 1, 0), col}}
    end
  end

  defp scroll_region_up(emulator, count, capture?) do
    {grid, evicted} =
      Grid.scroll_up(
        emulator.grid,
        emulator.scroll_top,
        emulator.scroll_bottom,
        count,
        emulator.style
      )

    scrollback =
      if capture? and full_screen_region?(emulator) and not emulator.alt_screen? do
        Scrollback.push_many(emulator.scrollback, evicted)
      else
        emulator.scrollback
      end

    %{emulator | grid: grid, scrollback: scrollback} |> damage_region()
  end

  defp scroll_region_down(emulator, count) do
    grid =
      Grid.scroll_down(
        emulator.grid,
        emulator.scroll_top,
        emulator.scroll_bottom,
        count,
        emulator.style
      )

    %{emulator | grid: grid} |> damage_region()
  end

  defp full_screen_region?(emulator) do
    emulator.scroll_top == 0 and emulator.scroll_bottom == emulator.grid.rows
  end

  defp tab_forward(emulator, count) do
    {row, col} = emulator.cursor
    cols = emulator.grid.cols

    target =
      Enum.reduce(1..count//1, col, fn _, current ->
        next_tab(emulator.tabs, current, cols)
      end)

    %{emulator | cursor: {row, target}, pending_wrap: false}
  end

  defp tab_backward(emulator, count) do
    {row, col} = emulator.cursor

    target =
      Enum.reduce(1..count//1, col, fn _, current ->
        emulator.tabs |> Enum.filter(&(&1 < current)) |> Enum.max(fn -> 0 end)
      end)

    %{emulator | cursor: {row, target}, pending_wrap: false}
  end

  defp next_tab(tabs, col, cols) do
    tabs
    |> Enum.filter(&(&1 > col))
    |> Enum.min(fn -> cols - 1 end)
    |> min(cols - 1)
  end

  defp default_tabs(cols) do
    MapSet.new(Stream.iterate(@tab_width, &(&1 + @tab_width)) |> Enum.take_while(&(&1 < cols)))
  end

  defp csi(emulator, ?A, params, _inter, _private),
    do: move_cursor(emulator, -count(params, 0), 0)

  defp csi(emulator, ?B, params, _inter, _private), do: move_cursor(emulator, count(params, 0), 0)
  defp csi(emulator, ?C, params, _inter, _private), do: move_cursor(emulator, 0, count(params, 0))

  defp csi(emulator, ?D, params, _inter, _private),
    do: move_cursor(emulator, 0, -count(params, 0))

  defp csi(emulator, ?E, params, _inter, _private),
    do: emulator |> move_cursor(count(params, 0), 0) |> carriage_return()

  defp csi(emulator, ?F, params, _inter, _private),
    do: emulator |> move_cursor(-count(params, 0), 0) |> carriage_return()

  defp csi(emulator, final, params, _inter, _private) when final in [?G, ?`] do
    {row, _col} = emulator.cursor
    place_cursor(emulator, row, count(params, 0) - 1)
  end

  defp csi(emulator, final, params, _inter, _private) when final in [?H, ?f] do
    row = count(params, 0) - 1
    col = count(params, 1) - 1
    place_cursor(emulator, absolute_row(emulator, row), col)
  end

  defp csi(emulator, ?d, params, _inter, _private) do
    {_row, col} = emulator.cursor
    place_cursor(emulator, absolute_row(emulator, count(params, 0) - 1), col)
  end

  defp csi(emulator, ?I, params, _inter, _private), do: tab_forward(emulator, count(params, 0))
  defp csi(emulator, ?Z, params, _inter, _private), do: tab_backward(emulator, count(params, 0))

  defp csi(emulator, ?J, params, _inter, _private), do: erase_display(emulator, mode(params, 0))
  defp csi(emulator, ?K, params, _inter, _private), do: erase_line(emulator, mode(params, 0))

  defp csi(emulator, ?L, params, _inter, _private) do
    {row, _col} = emulator.cursor

    grid =
      Grid.insert_lines(
        emulator.grid,
        row,
        emulator.scroll_top,
        emulator.scroll_bottom,
        count(params, 0),
        emulator.style
      )

    %{emulator | grid: grid} |> damage_region()
  end

  defp csi(emulator, ?M, params, _inter, _private) do
    {row, _col} = emulator.cursor

    grid =
      Grid.delete_lines(
        emulator.grid,
        row,
        emulator.scroll_top,
        emulator.scroll_bottom,
        count(params, 0),
        emulator.style
      )

    %{emulator | grid: grid} |> damage_region()
  end

  defp csi(emulator, ?@, params, _inter, _private),
    do: edit_row(emulator, &Grid.insert_chars/5, params)

  defp csi(emulator, ?P, params, _inter, _private),
    do: edit_row(emulator, &Grid.delete_chars/5, params)

  defp csi(emulator, ?X, params, _inter, _private),
    do: edit_row(emulator, &Grid.erase_chars/5, params)

  defp csi(emulator, ?S, params, _inter, _private),
    do: scroll_region_up(emulator, count(params, 0), false)

  defp csi(emulator, ?T, params, _inter, _private),
    do: scroll_region_down(emulator, count(params, 0))

  defp csi(emulator, ?m, params, _inter, _private) do
    %{emulator | style: Style.apply_sgr(emulator.style, params)}
  end

  defp csi(emulator, ?r, params, _inter, _private), do: set_scroll_region(emulator, params)

  defp csi(emulator, ?h, params, _inter, ??), do: set_dec_modes(emulator, params, true)
  defp csi(emulator, ?l, params, _inter, ??), do: set_dec_modes(emulator, params, false)
  defp csi(emulator, ?h, params, _inter, nil), do: set_ansi_modes(emulator, params, true)
  defp csi(emulator, ?l, params, _inter, nil), do: set_ansi_modes(emulator, params, false)

  defp csi(emulator, ?s, _params, _inter, nil), do: save_cursor(emulator)
  defp csi(emulator, ?u, _params, _inter, nil), do: restore_cursor(emulator)

  defp csi(emulator, ?g, params, _inter, _private), do: clear_tabs(emulator, mode(params, 0))

  defp csi(emulator, _final, _params, _inter, _private), do: emulator

  defp edit_row(emulator, fun, params) do
    {row, col} = emulator.cursor
    grid = fun.(emulator.grid, row, col, count(params, 0), emulator.style)
    %{emulator | grid: grid} |> damage_row(row)
  end

  defp erase_display(emulator, 3) do
    %{emulator | scrollback: Scrollback.clear(emulator.scrollback)}
  end

  defp erase_display(emulator, code) do
    {row, col} = emulator.cursor
    grid = Grid.erase_display(emulator.grid, row, col, erase_mode(code), emulator.style)

    %{emulator | grid: grid, pending_wrap: false, cleared?: emulator.cleared? or code in [2, 3]}
    |> damage_all()
  end

  defp erase_line(emulator, code) do
    {row, col} = emulator.cursor
    grid = Grid.erase_line(emulator.grid, row, col, erase_mode(code), emulator.style)
    %{emulator | grid: grid, pending_wrap: false} |> damage_row(row)
  end

  defp erase_mode(1), do: :to_start
  defp erase_mode(2), do: :all
  defp erase_mode(_), do: :to_end

  defp set_scroll_region(emulator, []) do
    %{emulator | scroll_top: 0, scroll_bottom: emulator.grid.rows} |> home_cursor()
  end

  defp set_scroll_region(emulator, params) do
    rows = emulator.grid.rows
    top = count(params, 0) - 1
    bottom = param(params, 1) || rows

    if top >= 0 and bottom <= rows and bottom - top >= 2 do
      %{emulator | scroll_top: top, scroll_bottom: bottom} |> home_cursor()
    else
      emulator
    end
  end

  defp home_cursor(emulator), do: place_cursor(emulator, absolute_row(emulator, 0), 0)

  defp absolute_row(emulator, row) do
    if mode?(emulator, :origin), do: emulator.scroll_top + row, else: row
  end

  defp set_dec_modes(emulator, params, on?) do
    Enum.reduce(params, emulator, fn param, acc -> set_dec_mode(acc, first(param), on?) end)
  end

  defp set_dec_mode(emulator, 1, on?), do: put_mode(emulator, :app_cursor_keys, on?)
  defp set_dec_mode(emulator, 6, on?), do: emulator |> put_mode(:origin, on?) |> home_cursor()
  defp set_dec_mode(emulator, 7, on?), do: put_mode(emulator, :autowrap, on?)
  defp set_dec_mode(emulator, 9, on?), do: put_mode(emulator, :mouse_x10, on?)
  defp set_dec_mode(emulator, 25, on?), do: put_mode(emulator, :cursor_visible, on?)
  defp set_dec_mode(emulator, 1000, on?), do: put_mode(emulator, :mouse_normal, on?)
  defp set_dec_mode(emulator, 1002, on?), do: put_mode(emulator, :mouse_buttons, on?)
  defp set_dec_mode(emulator, 1003, on?), do: put_mode(emulator, :mouse_any, on?)
  defp set_dec_mode(emulator, 1004, on?), do: put_mode(emulator, :focus_events, on?)
  defp set_dec_mode(emulator, 1005, on?), do: put_mode(emulator, :mouse_utf8, on?)
  defp set_dec_mode(emulator, 1006, on?), do: put_mode(emulator, :mouse_sgr, on?)
  defp set_dec_mode(emulator, 2004, on?), do: put_mode(emulator, :bracketed_paste, on?)
  defp set_dec_mode(emulator, 1048, true), do: save_cursor(emulator)
  defp set_dec_mode(emulator, 1048, false), do: restore_cursor(emulator)

  defp set_dec_mode(emulator, code, on?) when code in [47, 1047, 1049] do
    switch_screen(emulator, on?, code == 1049)
  end

  defp set_dec_mode(emulator, _code, _on?), do: emulator

  defp set_ansi_modes(emulator, params, on?) do
    Enum.reduce(params, emulator, fn param, acc ->
      case first(param) do
        4 -> put_mode(acc, :insert, on?)
        _ -> acc
      end
    end)
  end

  defp put_mode(emulator, mode, on?), do: %{emulator | modes: Map.put(emulator.modes, mode, on?)}

  defp switch_screen(%{alt_screen?: true} = emulator, true, _save?), do: emulator
  defp switch_screen(%{alt_screen?: false} = emulator, false, _save?), do: emulator

  defp switch_screen(emulator, true, save?) do
    emulator = if save?, do: save_cursor(emulator), else: emulator

    %{
      emulator
      | saved_grid: emulator.grid,
        grid: Grid.new(emulator.grid.cols, emulator.grid.rows),
        alt_screen?: true,
        pending_wrap: false
    }
    |> damage_all()
  end

  defp switch_screen(emulator, false, restore?) do
    emulator = %{
      emulator
      | grid: emulator.saved_grid || Grid.new(emulator.grid.cols, emulator.grid.rows),
        saved_grid: nil,
        alt_screen?: false,
        pending_wrap: false
    }

    if restore?, do: restore_cursor(emulator) |> damage_all(), else: damage_all(emulator)
  end

  defp save_cursor(emulator) do
    %{emulator | saved_cursor: {emulator.cursor, emulator.style}}
  end

  defp restore_cursor(%{saved_cursor: nil} = emulator), do: emulator

  defp restore_cursor(%{saved_cursor: {cursor, style}} = emulator) do
    %{emulator | cursor: clamp(emulator, cursor), style: style, pending_wrap: false}
  end

  defp clear_tabs(emulator, 3), do: %{emulator | tabs: MapSet.new()}

  defp clear_tabs(emulator, _code) do
    {_row, col} = emulator.cursor
    %{emulator | tabs: MapSet.delete(emulator.tabs, col)}
  end

  defp esc(emulator, ?7, _inter), do: save_cursor(emulator)
  defp esc(emulator, ?8, [?#]), do: alignment_pattern(emulator)
  defp esc(emulator, ?8, _inter), do: restore_cursor(emulator)
  defp esc(emulator, ?D, _inter), do: line_feed(emulator)
  defp esc(emulator, ?E, _inter), do: emulator |> line_feed() |> carriage_return()
  defp esc(emulator, ?M, _inter), do: reverse_index(emulator)
  defp esc(emulator, ?H, _inter), do: set_tab_stop(emulator)
  defp esc(emulator, ?c, _inter), do: full_reset(emulator)
  defp esc(emulator, ?=, _inter), do: put_mode(emulator, :app_keypad, true)
  defp esc(emulator, ?>, _inter), do: put_mode(emulator, :app_keypad, false)
  defp esc(emulator, _final, _inter), do: emulator

  defp set_tab_stop(emulator) do
    {_row, col} = emulator.cursor
    %{emulator | tabs: MapSet.put(emulator.tabs, col)}
  end

  defp alignment_pattern(emulator) do
    grid = emulator.grid

    filled =
      Enum.reduce(0..(grid.rows - 1)//1, grid, fn row, acc ->
        Enum.reduce(0..(grid.cols - 1)//1, acc, fn col, inner ->
          Grid.put(inner, row, col, Cell.new("E"))
        end)
      end)

    %{emulator | grid: filled, cursor: {0, 0}, pending_wrap: false} |> damage_all()
  end

  defp full_reset(emulator) do
    %{
      emulator
      | grid: Grid.new(emulator.grid.cols, emulator.grid.rows),
        saved_grid: nil,
        cursor: {0, 0},
        saved_cursor: nil,
        style: Style.default(),
        scroll_top: 0,
        scroll_bottom: emulator.grid.rows,
        pending_wrap: false,
        alt_screen?: false,
        tabs: default_tabs(emulator.grid.cols),
        modes: @default_modes
    }
    |> damage_all()
  end

  defp osc(emulator, payload) do
    case String.split(payload, ";", parts: 2) do
      [code, rest] when code in ["0", "2"] -> %{emulator | title: rest}
      ["8", rest] -> set_hyperlink(emulator, rest)
      _ -> emulator
    end
  end

  defp set_hyperlink(emulator, rest) do
    url =
      case String.split(rest, ";", parts: 2) do
        [_params, ""] -> nil
        [_params, url] -> url
        _ -> nil
      end

    %{emulator | style: %{emulator.style | hyperlink: url}}
  end

  defp move_cursor(emulator, rows, cols) do
    {row, col} = emulator.cursor
    place_cursor(emulator, row + rows, col + cols)
  end

  defp place_cursor(emulator, row, col) do
    %{emulator | cursor: clamp(emulator, {row, col}), pending_wrap: false}
  end

  defp clamp(emulator, {row, col}) do
    {
      row |> max(0) |> min(emulator.grid.rows - 1),
      col |> max(0) |> min(emulator.grid.cols - 1)
    }
  end

  defp damage_row(%{damage: :all} = emulator, _row), do: emulator
  defp damage_row(emulator, row), do: %{emulator | damage: MapSet.put(emulator.damage, row)}

  defp damage_region(%{damage: :all} = emulator), do: emulator

  defp damage_region(emulator) do
    if full_screen_region?(emulator) do
      damage_all(emulator)
    else
      rows = emulator.scroll_top..(emulator.scroll_bottom - 1)//1
      %{emulator | damage: Enum.into(rows, emulator.damage)}
    end
  end

  defp damage_all(emulator), do: %{emulator | damage: :all}

  defp param(params, index) do
    params |> Enum.at(index) |> first()
  end

  defp first(nil), do: nil
  defp first([]), do: nil
  defp first([value | _]), do: value

  defp count(params, index) do
    case param(params, index) do
      nil -> 1
      0 -> 1
      value -> value
    end
  end

  defp mode(params, index), do: param(params, index) || 0
end
