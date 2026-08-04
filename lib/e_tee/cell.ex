defmodule ETee.Cell do
  @moduledoc """
  One character cell.

  `char` holds a whole grapheme cluster, not a codepoint, so combining marks stay
  attached to the character they modify. `width` is the display width from
  `ETee.CharacterWidth`.

  A double-width grapheme occupies two cells: the grapheme itself with `width: 2`,
  followed by `spacer/0`, which carries no text and has `width: 0`. Consumers
  rendering a row skip spacers rather than emitting them.
  """

  alias ETee.{CharacterWidth, Style}

  defstruct char: " ", style: %Style{}, width: 1

  @type t :: %__MODULE__{char: String.t(), style: Style.t(), width: 0..2}

  @doc "A cell holding a grapheme, with its display width measured."
  @spec new(String.t(), Style.t()) :: t()
  def new(char, style \\ %Style{}) do
    %__MODULE__{char: char, style: style, width: CharacterWidth.grapheme(char)}
  end

  @doc "An empty cell carrying the default style."
  @spec blank() :: t()
  def blank, do: %__MODULE__{}

  @doc "An empty cell carrying a specific style, as erasing with a background colour produces."
  @spec blank(Style.t()) :: t()
  def blank(%Style{} = style), do: %__MODULE__{style: style}

  @doc "The zero-width placeholder that follows a double-width grapheme."
  @spec spacer() :: t()
  def spacer, do: %__MODULE__{char: "", width: 0}

  @doc "The zero-width placeholder carrying a specific style."
  @spec spacer(Style.t()) :: t()
  def spacer(%Style{} = style), do: %__MODULE__{char: "", style: style, width: 0}

  @doc "True when the cell is the placeholder half of a double-width grapheme."
  @spec spacer?(t()) :: boolean()
  def spacer?(%__MODULE__{width: 0}), do: true
  def spacer?(%__MODULE__{}), do: false

  @doc "True when the cell holds no visible text."
  @spec blank?(t()) :: boolean()
  def blank?(%__MODULE__{char: char}), do: char == " " or char == ""
end
