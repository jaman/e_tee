defmodule ETee.Style do
  @moduledoc """
  Foreground, background, and text attributes for a cell.

  Attributes are held as a bitmask; the predicates below test individual bits.

  `apply_sgr/2` takes the parameter shape the parser produces: a list of
  semicolon-separated parameters, each of which is itself a list of colon-separated
  subparameters. `ESC[1;31m` arrives as `[[1], [31]]`, and `ESC[38:2::10:20:30m` as
  `[[38, 2, nil, 10, 20, 30]]`. A reset clears colour and attributes but leaves
  `hyperlink` untouched.
  """

  import Bitwise

  alias ETee.Color

  @bold 1
  @dim 2
  @italic 4
  @underline 8
  @blink 16
  @reverse 32
  @hidden 64
  @strikethrough 128
  @double_underline 256

  defstruct fg: :default, bg: :default, attrs: 0, hyperlink: nil

  @type t :: %__MODULE__{
          fg: Color.t(),
          bg: Color.t(),
          attrs: non_neg_integer(),
          hyperlink: String.t() | nil
        }
  @type params :: [[integer() | nil]]

  @doc "The style a freshly reset terminal writes with."
  @spec default() :: t()
  def default, do: %__MODULE__{}

  @doc "True when the style carries no colour and no attributes."
  @spec default?(t()) :: boolean()
  def default?(%__MODULE__{fg: :default, bg: :default, attrs: 0, hyperlink: nil}), do: true
  def default?(%__MODULE__{}), do: false

  @doc "True when the bold attribute is set."
  @spec bold?(t()) :: boolean()
  def bold?(%__MODULE__{attrs: attrs}), do: (attrs &&& @bold) != 0

  @doc "True when the dim attribute is set."
  @spec dim?(t()) :: boolean()
  def dim?(%__MODULE__{attrs: attrs}), do: (attrs &&& @dim) != 0

  @doc "True when the italic attribute is set."
  @spec italic?(t()) :: boolean()
  def italic?(%__MODULE__{attrs: attrs}), do: (attrs &&& @italic) != 0

  @doc "True when the single underline attribute is set."
  @spec underline?(t()) :: boolean()
  def underline?(%__MODULE__{attrs: attrs}), do: (attrs &&& @underline) != 0

  @doc "True when the double underline attribute is set."
  @spec double_underline?(t()) :: boolean()
  def double_underline?(%__MODULE__{attrs: attrs}), do: (attrs &&& @double_underline) != 0

  @doc "True when the blink attribute is set."
  @spec blink?(t()) :: boolean()
  def blink?(%__MODULE__{attrs: attrs}), do: (attrs &&& @blink) != 0

  @doc "True when the reverse video attribute is set."
  @spec reverse?(t()) :: boolean()
  def reverse?(%__MODULE__{attrs: attrs}), do: (attrs &&& @reverse) != 0

  @doc "True when the hidden attribute is set."
  @spec hidden?(t()) :: boolean()
  def hidden?(%__MODULE__{attrs: attrs}), do: (attrs &&& @hidden) != 0

  @doc "True when the strikethrough attribute is set."
  @spec strikethrough?(t()) :: boolean()
  def strikethrough?(%__MODULE__{attrs: attrs}), do: (attrs &&& @strikethrough) != 0

  @doc """
  Fold a Select Graphic Rendition parameter list into a style.

  An empty parameter list is a reset, matching `ESC[m`.
  """
  @spec apply_sgr(t(), params()) :: t()
  def apply_sgr(style, []), do: reset(style)
  def apply_sgr(style, params), do: reduce_params(style, params)

  defp reduce_params(style, []), do: style

  defp reduce_params(style, [[38, 5, index] | rest]),
    do: reduce_params(%{style | fg: clamp_index(index)}, rest)

  defp reduce_params(style, [[48, 5, index] | rest]),
    do: reduce_params(%{style | bg: clamp_index(index)}, rest)

  defp reduce_params(style, [[38, 2 | channels] | rest]),
    do: reduce_params(%{style | fg: truecolor(channels)}, rest)

  defp reduce_params(style, [[48, 2 | channels] | rest]),
    do: reduce_params(%{style | bg: truecolor(channels)}, rest)

  defp reduce_params(style, [[38], [5], [index] | rest]),
    do: reduce_params(%{style | fg: clamp_index(index)}, rest)

  defp reduce_params(style, [[48], [5], [index] | rest]),
    do: reduce_params(%{style | bg: clamp_index(index)}, rest)

  defp reduce_params(style, [[38], [2], [r], [g], [b] | rest]),
    do: reduce_params(%{style | fg: truecolor([r, g, b])}, rest)

  defp reduce_params(style, [[48], [2], [r], [g], [b] | rest]),
    do: reduce_params(%{style | bg: truecolor([r, g, b])}, rest)

  defp reduce_params(style, [[] | rest]), do: reduce_params(apply_code(style, 0), rest)
  defp reduce_params(style, [[code | _] | rest]), do: reduce_params(apply_code(style, code), rest)

  defp apply_code(style, code) when code in [0, nil], do: reset(style)
  defp apply_code(style, 1), do: set(style, @bold)
  defp apply_code(style, 2), do: set(style, @dim)
  defp apply_code(style, 3), do: set(style, @italic)
  defp apply_code(style, 4), do: set(style, @underline)
  defp apply_code(style, 5), do: set(style, @blink)
  defp apply_code(style, 6), do: set(style, @blink)
  defp apply_code(style, 7), do: set(style, @reverse)
  defp apply_code(style, 8), do: set(style, @hidden)
  defp apply_code(style, 9), do: set(style, @strikethrough)
  defp apply_code(style, 21), do: set(style, @double_underline)
  defp apply_code(style, 22), do: clear(style, @bold ||| @dim)
  defp apply_code(style, 23), do: clear(style, @italic)
  defp apply_code(style, 24), do: clear(style, @underline ||| @double_underline)
  defp apply_code(style, 25), do: clear(style, @blink)
  defp apply_code(style, 27), do: clear(style, @reverse)
  defp apply_code(style, 28), do: clear(style, @hidden)
  defp apply_code(style, 29), do: clear(style, @strikethrough)
  defp apply_code(style, code) when code in 30..37, do: %{style | fg: code - 30}
  defp apply_code(style, 39), do: %{style | fg: :default}
  defp apply_code(style, code) when code in 40..47, do: %{style | bg: code - 40}
  defp apply_code(style, 49), do: %{style | bg: :default}
  defp apply_code(style, code) when code in 90..97, do: %{style | fg: code - 90 + 8}
  defp apply_code(style, code) when code in 100..107, do: %{style | bg: code - 100 + 8}
  defp apply_code(style, _code), do: style

  defp reset(%__MODULE__{hyperlink: link}), do: %__MODULE__{hyperlink: link}

  defp set(style, bit), do: %{style | attrs: style.attrs ||| bit}
  defp clear(style, bit), do: %{style | attrs: style.attrs &&& bnot(bit)}

  defp truecolor([r, g, b]), do: {channel(r), channel(g), channel(b)}
  defp truecolor([_colorspace, r, g, b]), do: {channel(r), channel(g), channel(b)}
  defp truecolor([_colorspace, r, g, b | _]), do: {channel(r), channel(g), channel(b)}
  defp truecolor(_), do: :default

  defp channel(value) when is_integer(value) and value >= 0 and value <= 255, do: value
  defp channel(value) when is_integer(value) and value > 255, do: 255
  defp channel(_), do: 0

  defp clamp_index(index) when is_integer(index) and index >= 0 and index <= 255, do: index
  defp clamp_index(_), do: :default
end
