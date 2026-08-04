defmodule ETee do
  @moduledoc """
  A terminal emulator: bytes in, cell grid out.

  Feed the byte stream a program writes to a terminal, and read back what that
  program drew — grid, cursor, styles, modes, scrollback.

      iex> ETee.new(20, 3) |> ETee.feed("\\e[1;31mred\\e[0m and plain") |> ETee.line(0)
      "red and plain"

  Nothing here opens a terminal or performs a syscall, so the bytes may come from a
  pty, a socket, a file, or a recorded session.

  ## Feeding

  `feed/2` accepts bytes however they were chopped. Partial state — a half-read
  parameter list, an unterminated OSC payload, a UTF-8 character split
  mid-codepoint — is carried in the returned terminal, so a sequence split across
  calls behaves as one whole call.

  ## Damage

  `damage/1` returns the rows whose content changed since the last `clear_damage/1`.
  Feeding does not paint anything; a consumer chooses when to read damage and clear
  it.
  """

  alias ETee.{Emulator, Grid, Scrollback}

  @type t :: Emulator.t()

  @doc """
  A blank terminal of the given size.

  Options:

    * `:scrollback` — rows of history to retain, default 1000
  """
  @spec new(pos_integer(), pos_integer(), keyword()) :: t()
  defdelegate new(cols, rows, opts \\ []), to: Emulator

  @doc "Feed bytes to the terminal."
  @spec feed(t(), binary()) :: t()
  defdelegate feed(terminal, bytes), to: Emulator

  @doc "Resize the terminal, clamping the cursor into the new bounds."
  @spec resize(t(), pos_integer(), pos_integer()) :: t()
  defdelegate resize(terminal, cols, rows), to: Emulator

  @doc "The visible grid."
  @spec grid(t()) :: Grid.t()
  defdelegate grid(terminal), to: Emulator

  @doc "The cursor position as `{row, col}`, zero-based."
  @spec cursor(t()) :: {non_neg_integer(), non_neg_integer()}
  defdelegate cursor(terminal), to: Emulator

  @doc "The style subsequent text will be written with."
  @spec style(t()) :: ETee.Style.t()
  defdelegate style(terminal), to: Emulator

  @doc "The window title last set by the program."
  @spec title(t()) :: String.t()
  defdelegate title(terminal), to: Emulator

  @doc "Rows that have scrolled off the top of the primary screen."
  @spec scrollback(t()) :: ETee.Scrollback.t()
  defdelegate scrollback(terminal), to: Emulator

  @doc "True while the alternate screen is in use."
  @spec alt_screen?(t()) :: boolean()
  defdelegate alt_screen?(terminal), to: Emulator

  @doc """
  True when the program has been painting a screen rather than printing output.

  True while the alternate screen is in use, and true once the whole display has been
  erased provided nothing has scrolled off the top.
  """
  @spec full_screen?(t()) :: boolean()
  defdelegate full_screen?(terminal), to: Emulator

  @doc "True once the program has erased the whole display."
  @spec cleared?(t()) :: boolean()
  defdelegate cleared?(terminal), to: Emulator

  @doc "How many rows that scrolled off the top are still held."
  @spec scrolled(t()) :: non_neg_integer()
  defdelegate scrolled(terminal), to: Emulator

  @doc "How many rows of the screen the program has written."
  @spec used_rows(t()) :: pos_integer()
  defdelegate used_rows(terminal), to: Emulator

  @doc "True unless the program has hidden the cursor."
  @spec cursor_visible?(t()) :: boolean()
  defdelegate cursor_visible?(terminal), to: Emulator

  @doc "Whether a mode the program can set is currently on."
  @spec mode?(t(), Emulator.mode()) :: boolean()
  defdelegate mode?(terminal, mode), to: Emulator

  @doc "Rows whose content changed since the last `clear_damage/1`."
  @spec damage(t()) :: MapSet.t(non_neg_integer())
  defdelegate damage(terminal), to: Emulator

  @doc "Forget which rows are dirty, after painting them."
  @spec clear_damage(t()) :: t()
  defdelegate clear_damage(terminal), to: Emulator

  @doc "The text of one row, trailing blanks removed."
  @spec line(t(), non_neg_integer()) :: String.t()
  def line(terminal, row) do
    terminal |> grid() |> Grid.row_text(row) |> String.trim_trailing()
  end

  @doc """
  A row as a list of `{text, style}` runs, left to right.

  Each run is a span of adjacent columns sharing one style. Runs cover the full width
  of the row, blanks included.
  """
  @spec row_runs(t(), non_neg_integer()) :: [{String.t(), ETee.Style.t()}]
  def row_runs(terminal, row), do: terminal |> grid() |> Grid.row_runs(row)

  @doc """
  The rows that have scrolled off the top, oldest first, as `{text, style}` runs.

  Scrollback is held outside the grid, so erasing the display leaves it intact. Only
  `ESC[3J` discards it. Rows are retained up to the `:scrollback` limit given to `new/3`.
  """
  @spec scrollback_runs(t()) :: [[{String.t(), ETee.Style.t()}]]
  def scrollback_runs(terminal) do
    terminal |> scrollback() |> Scrollback.to_list() |> Enum.map(&Grid.line_runs/1)
  end

  @doc "The cells of one row as a dense list, `cols` long."
  @spec row_cells(t(), non_neg_integer()) :: [ETee.Cell.t()]
  def row_cells(terminal, row), do: terminal |> grid() |> Grid.row_cells(row)

  @doc "The whole screen as text, one string per row, trailing blanks removed."
  @spec screen_text(t()) :: [String.t()]
  def screen_text(terminal) do
    terminal |> grid() |> Grid.to_text() |> Enum.map(&String.trim_trailing/1)
  end
end
